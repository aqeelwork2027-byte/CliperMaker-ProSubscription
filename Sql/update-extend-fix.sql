-- ============================================================
-- EXTEND FIX - Supabase SQL Editor mein run karein
-- ============================================================
-- Ab +1M click kare to AAJ se 1 month, +6M click kare to AAJ se 6 months
-- Purani expiry ignore hogi — nayi subscription aaj se start
-- ============================================================

create or replace function public.admin_extend_subscriber(
  p_admin_key text,
  p_id uuid,
  p_months integer
)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
  v_exists boolean;
  v_price integer;
  v_plan text;
  v_new_expiry timestamptz;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  select exists(select 1 from public.subscribers where id = p_id) into v_exists;
  if not v_exists then
    return json_build_object('success', false, 'error', 'User nahi mila');
  end if;

  -- Hamesha AAJ se months add honge
  v_new_expiry := now() + (p_months || ' months')::interval;

  -- Price aur plan calculate karein
  if p_months >= 6 then
    v_price := 5000;
    v_plan := '6months';
  else
    v_price := 1000 * p_months;
    v_plan := 'monthly';
  end if;

  update public.subscribers
  set expiry_date = v_new_expiry,
      is_active = true,
      plan = v_plan,
      price_paid = v_price,
      start_date = now()
  where id = p_id;

  return json_build_object(
    'success', true,
    'new_expiry', v_new_expiry,
    'price_added', v_price
  );
end;
$$;

-- ============================================================
-- Testuser ko bhi abhi fix karein (aaj se 1 month)
-- ============================================================
update public.subscribers
set expiry_date = now() + interval '1 month',
    start_date = now(),
    price_paid = 1000
where username = 'testuser';
