CREATE TABLE IF NOT EXISTS private.customer_intake_requests(
 organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
 request_id uuid NOT NULL, payload_hash text NOT NULL CHECK(payload_hash~'^[a-f0-9]{64}$'),
 intake_id uuid NOT NULL REFERENCES public.customer_intakes(id) ON DELETE CASCADE,
 PRIMARY KEY(organization_id,request_id), UNIQUE(intake_id)
);
ALTER TABLE private.customer_intake_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.customer_intake_requests FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.submit_customer_intake(p_payload jsonb, p_source text DEFAULT 'shop-qr'::text, p_session_token uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_org_id uuid;
  v_id uuid := gen_random_uuid();
  v_code text := 'IN-' || to_char(now() at time zone 'America/Chicago','YYMMDD') || '-' ||
                 upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  v_first text := trim(coalesce(p_payload->>'firstName',''));
  v_last text := trim(coalesce(p_payload->>'lastName',''));
  v_phone text := trim(coalesce(p_payload->>'phone',''));
  v_email text := trim(coalesce(p_payload->>'email',''));
  v_notes text := trim(coalesce(p_payload->>'requestNotes',''));
  v_source text := lower(trim(coalesce(p_source,'shop-qr')));
  v_services text[] := '{}'::text[];
  v_request_id uuid;
  v_request_hash text;
  v_prior_hash text;
  v_prior_id uuid;
  v_prior_code text;
begin
  if jsonb_typeof(p_payload) is distinct from 'object' then
    raise exception 'Invalid intake payload';
  end if;

  if length(v_first) < 1 or length(v_first) > 80
     or length(v_last) < 1 or length(v_last) > 80 then
    raise exception 'Name is required';
  end if;

  if length(v_phone) < 7 or length(v_phone) > 40 then
    raise exception 'A valid phone number is required';
  end if;

  if v_email <> '' and (length(v_email) > 320 or position('@' in v_email) < 2) then
    raise exception 'Invalid email address';
  end if;

  if coalesce(p_payload->>'contactConsent','false') <> 'true' then
    raise exception 'Contact consent is required';
  end if;

  if v_source !~ '^[a-z0-9_-]{1,40}$' then
    v_source := 'other';
  end if;

  if jsonb_typeof(p_payload->'services') = 'array' then
    select coalesce(array_agg(left(trim(s.value),100)), '{}'::text[])
      into v_services
    from jsonb_array_elements_text(p_payload->'services') as s(value)
    where trim(s.value) <> '';
  end if;

  if coalesce(array_length(v_services,1),0) > 12 then
    raise exception 'Too many service selections';
  end if;

  if coalesce(array_length(v_services,1),0) = 0 and v_notes = '' then
    raise exception 'Select a service or describe the requested work';
  end if;

  select id into v_org_id
  from public.organizations
  where slug = 'ttt'
  limit 1;

  if v_org_id is null then
    raise exception 'TTT organization is unavailable';
  end if;

  -- A request ID identifies a retry, not a QR session or customer identity.
  if p_payload ? 'requestId' then
    if coalesce(p_payload->>'requestId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
      raise exception 'Invalid request ID';
    end if;
    v_request_id := (p_payload->>'requestId')::uuid;
    v_request_hash := encode(sha256(convert_to(jsonb_build_object('payload',p_payload-'requestId','source',v_source,'session',p_session_token)::text,'UTF8')),'hex');
    perform pg_advisory_xact_lock(hashtextextended(v_org_id::text||':'||v_request_id::text,0));
    select r.payload_hash,i.id,i.intake_code into v_prior_hash,v_prior_id,v_prior_code
      from private.customer_intake_requests r join public.customer_intakes i on i.id=r.intake_id and i.organization_id=r.organization_id
      where r.organization_id=v_org_id and r.request_id=v_request_id;
    if found then
      if v_prior_hash is distinct from v_request_hash then raise exception 'Request ID already used with different details'; end if;
      return jsonb_build_object('id',v_prior_id,'intake_code',v_prior_code);
    end if;
  end if;

  insert into public.customer_intakes (
    id,organization_id,intake_code,source,session_token,
    first_name,middle_name,last_name,phone,email,
    address1,address2,city,state,postal_code,country,customer_notes,
    vehicle_year,vehicle_make,vehicle_model,vehicle_trim,vehicle_color,vehicle_type,plate,plate_state,vin,
    requested_services,request_notes,referral_source,contact_consent
  ) values (
    v_id,v_org_id,v_code,v_source,p_session_token,
    left(v_first,80),
    nullif(left(trim(coalesce(p_payload->>'middleName','')),80),''),
    left(v_last,80),
    left(v_phone,40),
    nullif(left(v_email,320),''),
    nullif(left(trim(coalesce(p_payload->>'address1','')),160),''),
    nullif(left(trim(coalesce(p_payload->>'address2','')),160),''),
    nullif(left(trim(coalesce(p_payload->>'city','')),100),''),
    nullif(left(trim(coalesce(p_payload->>'state','')),40),''),
    nullif(left(trim(coalesce(p_payload->>'postalCode','')),24),''),
    coalesce(nullif(left(trim(coalesce(p_payload->>'country','US')),60),''),'US'),
    nullif(left(trim(coalesce(p_payload->>'customerNotes','')),1000),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleYear','')),10),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleMake','')),80),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleModel','')),100),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleTrim','')),100),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleColor','')),80),''),
    nullif(left(trim(coalesce(p_payload->>'vehicleType','')),80),''),
    nullif(left(trim(coalesce(p_payload->>'plate','')),40),''),
    nullif(left(trim(coalesce(p_payload->>'plateState','')),40),''),
    nullif(left(upper(regexp_replace(trim(coalesce(p_payload->>'vin','')),'[^A-Za-z0-9]','','g')),17),''),
    v_services,
    nullif(left(v_notes,3000),''),
    nullif(left(trim(coalesce(p_payload->>'referralSource','')),100),''),
    true
  );

  if v_request_id is not null then
    insert into private.customer_intake_requests(organization_id,request_id,payload_hash,intake_id) values(v_org_id,v_request_id,v_request_hash,v_id);
  end if;
  return jsonb_build_object('id',v_id,'intake_code',v_code);
end;
$function$;

REVOKE EXECUTE ON FUNCTION public.submit_customer_intake(jsonb,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.submit_customer_intake(jsonb,text,uuid) TO service_role;
