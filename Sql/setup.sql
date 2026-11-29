-- ============================================================
-- CLIP MAKER PRO - SUPABASE SETUP
-- ============================================================
-- Yeh SQL Supabase ke SQL Editor mein paste karke run karein
-- (Supabase Dashboard > SQL Editor > New Query)
--
-- STEPS:
-- 1. supabase.com pe jaake free account banayein
-- 2. "New Project" create karein
-- 3. Project Settings > API se URL aur anon key copy karein
-- 4. SQL Editor mein yeh poora SQL paste karke "Run" dabayein
-- 5. app.html aur admin.html mein SUPABASE_URL aur SUPABASE_ANON_KEY daalein
-- ============================================================

-- Crypto extension (password hashing ke liye)
create extension if not exists pgcrypto;

-- ============================================================
-- 1. SUBSCRIBERS TABLE (Users ka data)
-- ============================================================
create table if not exists public.subscribers (
  id           uuid default gen_random_uuid() primary key,
  username     text unique not null,
  password     text not null,
  display_name text default '',
  plan         text check (plan in ('monthly', '6months')) not null default 'monthly',
  price_paid   integer default 0,
  start_date   timestamptz default now(),
  expiry_date  timestamptz not null,
  is_active    boolean default true,
  created_at   timestamptz default now()
);

-- ============================================================
-- 2. APP SETTINGS TABLE (Admin key store karne ke liye)
-- ============================================================
create table if not exists public.app_settings (
  key   text primary key,
  value text not null
);

-- Admin key set karein (YAHAN APNA SECRET KEY DAALEIN - koi bhi strong password)
insert into public.app_settings (key, value)
values ('admin_key', 'ClipMakerAdmin2024')
on conflict (key) do update set value = excluded.value;

-- ============================================================
-- 3. PASSWORD AUTO-HASH TRIGGER
-- Jab aap Supabase Table Editor se password daalein ya SQL se,
-- yeh automatically hash kar dega (plain text save nahi hoga)
-- ============================================================
create or replace function public.hash_password()
returns trigger as $$
begin
  if NEW.password is not null and left(NEW.password, 4) != '$2a$' then
    NEW.password = crypt(NEW.password, gen_salt('bf'));
  end if;
  return NEW;
end;
$$ language plpgsql;

drop trigger if exists trg_hash_password on public.subscribers;
create trigger trg_hash_password
before insert or update of password on public.subscribers
for each row execute function public.hash_password();

-- ============================================================
-- 4. ROW LEVEL SECURITY (Direct table access block)
-- ============================================================
alter table public.subscribers enable row level security;
alter table public.app_settings enable row level security;

-- ============================================================
-- 5. LOGIN FUNCTION (User login check karta hai)
-- ============================================================
create or replace function public.check_login(p_username text, p_password text)
returns json
language plpgsql
security definer
as $$
declare
  v_user public.subscribers%rowtype;
begin
  select * into v_user
  from public.subscribers
  where username = lower(trim(p_username))
    and password = crypt(p_password, password)
    and is_active = true;

  if v_user.id is null then
    return json_build_object('success', false, 'error', 'Username ya password ghalat hai');
  end if;

  if v_user.expiry_date < now() then
    return json_build_object('success', false, 'error', 'Aapki subscription khatam ho gayi hai. Admin se contact karein.');
  end if;

  return json_build_object(
    'success', true,
    'data', json_build_object(
      'id', v_user.id,
      'username', v_user.username,
      'display_name', v_user.display_name,
      'plan', v_user.plan,
      'expiry_date', v_user.expiry_date,
      'start_date', v_user.start_date
    )
  );
end;
$$;

-- ============================================================
-- 6. VERIFY SESSION (Page load pe check karta hai)
-- ============================================================
create or replace function public.verify_session(p_username text)
returns json
language plpgsql
security definer
as $$
declare
  v_user public.subscribers%rowtype;
begin
  select * into v_user
  from public.subscribers
  where username = lower(trim(p_username))
    and is_active = true
    and expiry_date > now();

  if v_user.id is null then
    return json_build_object('valid', false);
  end if;

  return json_build_object(
    'valid', true,
    'expiry_date', v_user.expiry_date,
    'plan', v_user.plan,
    'display_name', v_user.display_name
  );
end;
$$;

-- ============================================================
-- 7. ADMIN FUNCTIONS
-- ============================================================

-- Admin Login Check
create or replace function public.admin_login(p_admin_key text)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false);
  end if;
  return json_build_object('success', true);
end;
$$;

-- List All Subscribers
create or replace function public.admin_list_subscribers(p_admin_key text)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
  v_list json;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  select coalesce(json_agg(row_to_json(t) order by t.created_at desc), '[]'::json)
  into v_list
  from (
    select id, username, display_name, plan, price_paid,
           start_date, expiry_date, is_active, created_at,
           case when expiry_date > now() and is_active then 'active' else 'expired' end as status
    from public.subscribers
  ) t;

  return json_build_object('success', true, 'data', v_list);
end;
$$;

-- Add Subscriber
create or replace function public.admin_add_subscriber(
  p_admin_key text,
  p_username text,
  p_password text,
  p_display_name text default '',
  p_plan text default 'monthly',
  p_price_paid integer default 0,
  p_months integer default 1
)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
  v_id uuid;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  insert into public.subscribers (username, password, display_name, plan, price_paid, expiry_date)
  values (
    lower(trim(p_username)),
    p_password,
    coalesce(p_display_name, ''),
    p_plan,
    p_price_paid,
    now() + (p_months || ' months')::interval
  )
  returning id into v_id;

  return json_build_object('success', true, 'id', v_id);
exception when unique_violation then
  return json_build_object('success', false, 'error', 'Yeh username pehle se maujood hai');
end;
$$;

-- Toggle Active/Inactive
create or replace function public.admin_toggle_subscriber(
  p_admin_key text,
  p_id uuid,
  p_active boolean
)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  update public.subscribers set is_active = p_active where id = p_id;
  return json_build_object('success', true);
end;
$$;

-- Extend Subscription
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

  update public.subscribers
  set expiry_date = v_exp + (p_months || ' months')::interval,
      is_active = true
  where id = p_id;

  return json_build_object('success', true);
end;
$$;

-- Delete Subscriber
create or replace function public.admin_delete_subscriber(
  p_admin_key text,
  p_id uuid
)
returns json
language plpgsql
security definer
as $$
declare
  v_key text;
begin
  select value into v_key from public.app_settings where key = 'admin_key';
  if v_key is null or p_admin_key != v_key then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;

  delete from public.subscribers where id = p_id;
  return json_build_object('success', true);
end;
$$;

-- ============================================================
-- 8. GRANT PERMISSIONS (anon key se functions call ho sakein)
-- ============================================================
grant execute on function public.check_login(text, text) to anon, authenticated;
grant execute on function public.verify_session(text) to anon, authenticated;
grant execute on function public.admin_login(text) to anon, authenticated;
grant execute on function public.admin_list_subscribers(text) to anon, authenticated;
grant execute on function public.admin_add_subscriber(text, text, text, text, text, integer, integer) to anon, authenticated;
grant execute on function public.admin_toggle_subscriber(text, uuid, boolean) to anon, authenticated;
grant execute on function public.admin_extend_subscriber(text, uuid, integer) to anon, authenticated;
grant execute on function public.admin_delete_subscriber(text, uuid) to anon, authenticated;

-- ============================================================
-- 9. TEST: Pehla user add karein (example)
-- ============================================================
-- Yeh example hai - apni marzi se username/password rakhein
-- select public.admin_add_subscriber(
--   'YAHAN_APNA_ADMIN_KEY_DAALEIN',  -- admin key
--   'testuser',                        -- username
--   'test123',                         -- password
--   'Test User',                       -- display name
--   'monthly',                         -- plan: 'monthly' ya '6months'
--   1000,                              -- price paid (Rs.)
--   1                                  -- months (1 ya 6)
-- );

-- ============================================================
-- DONE! Ab app.html aur admin.html mein Supabase URL aur Key daalein
-- ============================================================
