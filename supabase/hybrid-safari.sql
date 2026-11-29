-- Additive, service-role-only billing foundation. Apply only after inspecting target schema.
create table if not exists public.safari_credit_ledger (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.safari_operators(id),
 delta integer not null check(delta <> 0),
 reference text not null unique,
 created_at timestamptz not null default now()
);
create table if not exists public.safari_day_codes (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.safari_operators(id),
 code_hash text not null unique,
 vehicle_ref text not null,
 safari_day date not null,
 redeemed_by uuid references public.safari_guides(id),
 redeemed_at timestamptz,
 created_at timestamptz not null default now(),
 unique(operator_id,vehicle_ref,safari_day)
);
alter table public.safari_credit_ledger enable row level security;
alter table public.safari_day_codes enable row level security;
revoke all on public.safari_credit_ledger,public.safari_day_codes from public,anon,authenticated;
grant select,insert,update on public.safari_credit_ledger,public.safari_day_codes to service_role;
create or replace function public.redeem_safari_day(p_operator uuid,p_guide uuid,p_hash text,p_day date)
returns jsonb language plpgsql security invoker set search_path=public,pg_temp as $$
declare o public.safari_operators%rowtype; c public.safari_day_codes%rowtype; balance bigint; is_trial boolean;
begin
 select * into o from public.safari_operators where id=p_operator for update;
 if not found then raise exception 'operator_not_found'; end if;
 if not exists(select 1 from public.safari_operator_guides where operator_id=p_operator and guide_id=p_guide and status='active') then raise exception 'guide_not_authorized'; end if;
 is_trial:=coalesce(o.subscription_status='trial' and o.trial_ends_at>now(),false);
 if not is_trial and not coalesce(o.subscription_status='active' and o.paid_through>now(),false) then raise exception 'subscription_inactive'; end if;
 select * into c from public.safari_day_codes where operator_id=p_operator and code_hash=p_hash and safari_day=p_day for update;
 if not found then raise exception 'invalid_code'; end if;
 if c.redeemed_at is not null then
   if c.redeemed_by=p_guide then return jsonb_build_object('id',c.id,'alreadyRedeemed',true); end if;
   raise exception 'code_used';
 end if;
 if not is_trial then
   select coalesce(sum(delta),0) into balance from public.safari_credit_ledger where operator_id=p_operator;
   if balance<1 then raise exception 'insufficient_credits'; end if;
   insert into public.safari_credit_ledger(operator_id,delta,reference) values(p_operator,-1,'day:'||c.id);
 end if;
 update public.safari_day_codes set redeemed_by=p_guide,redeemed_at=now() where id=c.id;
 return jsonb_build_object('id',c.id,'alreadyRedeemed',false);
end;$$;
revoke all on function public.redeem_safari_day(uuid,uuid,text,date) from public,anon,authenticated;
grant execute on function public.redeem_safari_day(uuid,uuid,text,date) to service_role;
