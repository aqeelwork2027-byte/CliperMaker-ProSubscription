-- Yeh SQL Supabase SQL Editor mein run karein
-- Extend function update: ab price_paid aur plan bhi update hoga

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
  v_exp timestamptz;
  v_price integer;
  v_plan text;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  select expiry_date into v_exp from public.subscribers where id = p_id;
  if v_exp is null then
    return json_build_object('success', false, 'error', 'User nahi mila');
  end if;

  -- Agar expiry guzar chuki hai to aaj se extend, warna expiry se
  if v_exp < now() then
    v_exp := now();
  end if;

  -- Price aur plan calculate karein
  if p_months >= 6 then
    v_price := 5000;
    v_plan := '6months';
  else
    v_price := 1000 * p_months;
    v_plan := 'monthly';
  end if;

  update public.subscribers
  set expiry_date = v_exp + (p_months || ' months')::interval,
      is_active = true,
      plan = v_plan,
      price_paid = price_paid + v_price,
      start_date = now()
  where id = p_id;

  return json_build_object(
    'success', true,
    'new_expiry', v_exp + (p_months || ' months')::interval,
    'price_added', v_price
  );
end;
$$;
