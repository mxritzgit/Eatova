-- An Apple refund describes one transaction, even if signed after the
-- next renewal. After the ownership check, order by purchaseDate first,
-- then by signedDate for that purchase. Keep the existing rebind rules.
-- CREATE OR REPLACE preserves the server-only grants from 20261025100000.

create or replace function public.record_store_subscription(
  p_user_id uuid,
  p_platform text,
  p_store_key text,
  p_product_id text,
  p_base_plan_id text,
  p_status text,
  p_expires_at timestamptz,
  p_auto_renewing boolean,
  p_environment text,
  p_ownership text,
  p_acknowledged boolean,
  p_linked_store_key text,
  p_last_transaction_id text,
  p_event_at timestamptz,
  p_rebind boolean default false,
  p_purchase_at timestamptz default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_row public.store_subscriptions%rowtype;
  v_inserted boolean := false;
  v_new_purchase boolean := false;
  v_stale boolean;
begin
  if p_user_id is null
    or p_platform is null or p_platform not in ('google', 'apple')
    or p_store_key is null or char_length(p_store_key) not between 1 and 4096
    or p_product_id is null or char_length(p_product_id) not between 1 and 200
    or (p_base_plan_id is not null and char_length(p_base_plan_id) not between 1 and 200)
    or p_status is null or p_status not in
      ('active', 'grace', 'canceled', 'on_hold', 'paused', 'pending', 'expired', 'revoked')
    or p_expires_at is null
    or p_environment is null or p_environment not in ('production', 'sandbox', 'test')
    or (p_ownership is not null and char_length(p_ownership) not between 1 and 64)
    or (p_linked_store_key is not null and char_length(p_linked_store_key) not between 1 and 4096)
    or (p_last_transaction_id is not null and char_length(p_last_transaction_id) not between 1 and 200)
  then
    raise exception 'invalid store subscription' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'invalid store subscription' using errcode = '22023';
  end if;

  select * into v_row from public.store_subscriptions s
    where s.platform = p_platform and s.store_key = p_store_key
    for update;
  if v_row.id is null then
    insert into public.store_subscriptions (
      user_id, platform, store_key, product_id, base_plan_id, status, expires_at,
      auto_renewing, environment, ownership, acknowledged, last_transaction_id,
      last_event_at, last_purchase_at
    ) values (
      p_user_id, p_platform, p_store_key, p_product_id, p_base_plan_id, p_status,
      p_expires_at, p_auto_renewing, p_environment, p_ownership,
      coalesce(p_acknowledged, false), p_last_transaction_id, p_event_at,
      p_purchase_at
    )
    on conflict (platform, store_key) do nothing;
    v_inserted := found;
    if not v_inserted then
      -- A concurrent first binding won; continue against its row.
      select * into v_row from public.store_subscriptions s
        where s.platform = p_platform and s.store_key = p_store_key
        for update;
    end if;
  end if;

  if not v_inserted then
    if v_row.user_id <> p_user_id and not (
      p_platform = 'apple' and coalesce(p_rebind, false) and p_purchase_at is not null
      and p_purchase_at > coalesce(v_row.last_purchase_at, '-infinity'::timestamptz)
    ) then
      return jsonb_build_object('outcome', 'owned_by_other',
        'tier', public.plan_tier_for(p_user_id));
    end if;
    v_stale := p_event_at < v_row.last_event_at;
    if p_platform = 'apple' then
      if p_event_at is null or p_purchase_at < v_row.last_purchase_at then
        v_stale := true;
      elsif p_purchase_at is null and v_row.last_purchase_at is not null
        and (p_last_transaction_id is null or p_last_transaction_id is distinct from v_row.last_transaction_id) then
        -- An undated transaction cannot displace a known purchase.
        v_stale := true;
      elsif p_purchase_at > v_row.last_purchase_at then
        -- Includes a newer purchase that passed the token-bound rebind
        -- check above. A refund for the old purchase may be signed later.
        v_new_purchase := true;
        v_stale := false;
      elsif v_row.status = 'revoked' and p_status <> 'revoked'
        and (v_row.last_event_at is null or p_event_at = v_row.last_event_at) then
        -- A refund reversal needs a strictly newer signed event.
        v_stale := true;
      end if;
    end if;
    if v_stale then
      return jsonb_build_object('outcome', 'stale',
        'tier', public.plan_tier_for(p_user_id));
    end if;
    update public.store_subscriptions s set
      -- Unchanged unless the rebind above allowed a newer Apple purchase.
      user_id = p_user_id,
      product_id = p_product_id,
      base_plan_id = coalesce(p_base_plan_id, s.base_plan_id),
      status = p_status,
      expires_at = p_expires_at,
      auto_renewing = coalesce(p_auto_renewing, s.auto_renewing),
      environment = p_environment,
      ownership = coalesce(p_ownership, s.ownership),
      acknowledged = coalesce(p_acknowledged, s.acknowledged),
      last_transaction_id = coalesce(p_last_transaction_id, s.last_transaction_id),
      last_event_at = case when v_new_purchase then p_event_at
                           else greatest(p_event_at, s.last_event_at) end,
      last_purchase_at = greatest(p_purchase_at, s.last_purchase_at),
      last_verified_at = now(),
      updated_at = now()
    where s.id = v_row.id;
  end if;

  -- Google linkedPurchaseToken: the replaced purchase of the same account
  -- stops entitling. Another account's row is never touched.
  if p_linked_store_key is not null and p_linked_store_key <> p_store_key then
    update public.store_subscriptions s set
      superseded_by = p_store_key,
      updated_at = now()
    where s.platform = p_platform
      and s.store_key = p_linked_store_key
      and s.user_id = p_user_id;
  end if;

  return jsonb_build_object('outcome', 'stored', 'tier', public.plan_tier_for(p_user_id));
end;
$$;
