(function publicCustomerIntake(){
  'use strict';
  const cfg=window.TTTSupabaseConfig;
  const form=document.getElementById('customerIntakeForm');
  const alertBox=document.getElementById('intakeAlert');
  const submitBtn=document.getElementById('submitIntakeBtn');
  const success=document.getElementById('intakeSuccess');
  const reference=document.getElementById('intakeReference');
  const startedAt=Date.now();
  let submissionId=null;
  const params=new URLSearchParams(location.search);
  const rawSource=(params.get('source')||'shop-qr').toLowerCase();
  const source=/^[a-z0-9_-]{1,40}$/.test(rawSource)?rawSource:'other';
  const rawSession=params.get('session')||'';
  const session=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(rawSession)?rawSession:null;
  const states='AL AK AZ AR CA CO CT DE FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY DC'.split(' ');
  const stateSelect=document.getElementById('stateSelect');
  const plateStateSelect=document.getElementById('plateStateSelect');
  states.forEach(s=>{stateSelect.insertAdjacentHTML('beforeend','<option>'+s+'</option>');plateStateSelect.insertAdjacentHTML('beforeend','<option>'+s+'</option>');});
  const vehicleCatalog=window.TTTVehicleOptions?.catalog||{};
  const vehicleColors=window.TTTVehicleOptions?.colors||[];
  const makeSelect=document.getElementById('vehicleMakeSelect');
  const modelSelect=document.getElementById('vehicleModelSelect');
  const colorSelect=document.getElementById('vehicleColorSelect');
  const makeOther=document.getElementById('vehicleMakeOther');
  const modelOther=document.getElementById('vehicleModelOther');
  const colorOther=document.getElementById('vehicleColorOther');

  function fillSelect(select,placeholder,items,otherLabel){
    select.innerHTML='<option value="">'+placeholder+'</option>'+items.map(x=>'<option>'+x+'</option>').join('')+'<option value="__other">'+otherLabel+'</option>';
  }
  function toggleOther(select,input){
    input.hidden=select.value!=='__other';
    if(input.hidden)input.value='';
  }
  function loadModels(){
    const make=makeSelect.value;
    const models=make&&make!=='__other'?(vehicleCatalog[make]||[]):[];
    fillSelect(modelSelect,'Select model',models,'Other / Not listed');
    modelOther.hidden=true;
  }
  fillSelect(makeSelect,'Select make',Object.keys(vehicleCatalog),'Other / Not listed');
  fillSelect(colorSelect,'Select color',vehicleColors.filter(x=>x!=='Other / Custom'),'Other / Custom');
  loadModels();
  makeSelect.addEventListener('change',()=>{toggleOther(makeSelect,makeOther);loadModels();if(makeSelect.value==='__other'){modelSelect.value='__other';toggleOther(modelSelect,modelOther);}});
  modelSelect.addEventListener('change',()=>toggleOther(modelSelect,modelOther));
  colorSelect.addEventListener('change',()=>toggleOther(colorSelect,colorOther));

  const vin=document.getElementById('vinInput');
  vin.addEventListener('input',()=>{vin.value=String(vin.value||'').toUpperCase().replace(/[^A-HJ-NPR-Z0-9]/g,'').slice(0,17);});

  if(!cfg){
    showError('Customer check-in is temporarily unavailable. Please speak with a TTT team member.');
    submitBtn.disabled=true;
    return;
  }

  function showError(message){
    alertBox.textContent=message;
    alertBox.hidden=false;
    alertBox.scrollIntoView({behavior:'smooth',block:'center'});
  }
  function clearError(){alertBox.hidden=true;alertBox.textContent='';}
  function value(fd,name){return String(fd.get(name)||'').trim();}
  function vehicleValue(fd,name){
    const selected=value(fd,name);
    return selected==='__other'?value(fd,name+'Other'):selected;
  }
  function selectedServices(){return [...form.querySelectorAll('input[name="services"]:checked')].map(el=>el.value);}

  form.addEventListener('submit',async(event)=>{
    event.preventDefault();
    if(submitBtn.disabled)return;
    clearError();
    if(!form.reportValidity())return;
    if(value(new FormData(form),'companyWebsite'))return;
    if(Date.now()-startedAt<1200){
      showError('Please review the form and try again.');
      return;
    }

    const fd=new FormData(form);
    const services=selectedServices();
    const requestNotes=value(fd,'requestNotes');
    if(!services.length&&!requestNotes){
      showError('Please select at least one service or describe what you need.');
      return;
    }

    const payload={
      firstName:value(fd,'firstName'),
      lastName:value(fd,'lastName'),
      phone:value(fd,'phone'),
      email:value(fd,'email'),
      address1:value(fd,'address1'),
      city:value(fd,'city'),
      state:value(fd,'state'),
      postalCode:value(fd,'postalCode'),
      country:value(fd,'country')||'US',
      customerNotes:value(fd,'customerNotes'),
      vehicleYear:value(fd,'vehicleYear'),
      vehicleMake:vehicleValue(fd,'vehicleMake'),
      vehicleModel:vehicleValue(fd,'vehicleModel'),
      vehicleTrim:value(fd,'vehicleTrim'),
      vehicleColor:vehicleValue(fd,'vehicleColor'),
      vehicleType:value(fd,'vehicleType'),
      plate:value(fd,'plate'),
      plateState:value(fd,'plateState'),
      vin:value(fd,'vin'),
      services,
      requestNotes,
      referralSource:value(fd,'referralSource'),
      contactConsent:fd.get('contactConsent')==='on'
    };

    if(!submissionId){
      if(!globalThis.crypto?.randomUUID){showError('Secure submission is unavailable. Please speak with a TTT team member.');return;}
      submissionId=crypto.randomUUID();
    }
    payload.requestId=submissionId;
    submitBtn.disabled=true;
    submitBtn.textContent='Sending to TTT…';
    try{
      const response=await fetch(cfg.url+'/functions/v1/ttt-public-api',{
        method:'POST',
        headers:{apikey:cfg.publishableKey,'Content-Type':'application/json'},
        body:JSON.stringify({action:'customer-intake',payload:{p_payload:payload,p_source:source,p_session_token:session}})
      });
      const result=await response.json().catch(()=>null);
      if(!response.ok||!result?.ok)throw new Error(result?.error||'Submission failed');
      const data=result.data;
      reference.textContent=data?.intake_code||'Received';
      submissionId=null;
      form.hidden=true;
      success.hidden=false;
      success.scrollIntoView({behavior:'smooth',block:'start'});
    }catch(error){
      console.warn('TTT customer intake submission failed',error?.message||error);
      showError('We could not confirm your submission. Retry with the same details, or speak with a TTT team member if you need to change them.');
      submitBtn.disabled=false;
      submitBtn.textContent='Submit to TTT';
    }
  });
})();