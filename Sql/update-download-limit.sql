-- ============================================================
-- DOWNLOAD LIMIT FEATURE - Supabase SQL Editor mein run karein
-- ============================================================
-- Yeh SQL subscribers table mein download tracking add karta hai
-- Test user ya kisi bhi user ko download limit laga sakte hain
-- ============================================================

-- 1. Naye columns add karein
alter table public.subscribers
  add column if not exists download_count integer default 0,
  add column if not exists download_limit integer default null;
-- download_limit = NULL means unlimited (paid users)
-- download_limit = 25  means max 25 downloads (test users)

-- ============================================================
-- 2. CHECK DOWNLOAD - App se har download se pehle call hoga
-- ============================================================
create or replace function public.check_download(p_username text)
returns json
language plpgsql
security definer
as $$
declare
  v_user record;
begin
  select id, download_count, download_limit, is_active, expiry_date
  into v_user
  from public.subscribers
  where username = lower(trim(p_username))
    and is_active = true
    and expiry_date > now();

  if v_user.id is null then
    return json_build_object('allowed', false, 'error', 'Session expired ya user inactive hai');
  end if;

  -- Agar limit set hai aur poori ho gayi
  if v_user.download_limit is not null and v_user.download_count >= v_user.download_limit then
    return json_build_object(
      'allowed', false,
      'error', 'Aapki download limit (' || v_user.download_limit || ') poori ho gayi hai. Admin se contact karein.',
      'count', v_user.download_count,
      'limit', v_user.download_limit
    );
  end if;

  -- Download allowed — count barhao
  update public.subscribers
  set download_count = download_count + 1
  where id = v_user.id;

  return json_build_object(
    'allowed', true,
    'count', v_user.download_count + 1,
    'limit', v_user.download_limit
  );
end;
$$;

-- ============================================================
-- 3. GET DOWNLOAD STATUS - UI mein remaining count dikhane ke liye
-- ============================================================
create or replace function public.get_download_status(p_username text)
returns json
language plpgsql
security definer
as $$
declare
  v_user record;
begin
  select download_count, download_limit
  into v_user
  from public.subscribers
  where username = lower(trim(p_username))
    and is_active = true
    and expiry_date > now();

  if v_user is null then
    return json_build_object('success', false);
  end if;

  return json_build_object(
    'success', true,
    'count', v_user.download_count,
    'limit', v_user.download_limit
  );
end;
$$;

-- ============================================================
-- 4. ADMIN: SET DOWNLOAD LIMIT
-- ============================================================
create or replace function public.admin_set_download_limit(
  p_admin_key text,
  p_id uuid,
  p_limit integer  -- NULL = unlimited, 25 = max 25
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

  update public.subscribers
  set download_limit = p_limit
  where id = p_id;

  return json_build_object('success', true);
end;
$$;

-- ============================================================
-- 5. ADMIN: RESET DOWNLOAD COUNT
-- ============================================================
create or replace function public.admin_reset_download_count(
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

  update public.subscribers
  set download_count = 0
  where id = p_id;

  return json_build_object('success', true);
end;
$$;

-- ============================================================
-- 6. LIST SUBSCRIBERS UPDATE - download info bhi return kare
-- ============================================================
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
           coalesce(download_count, 0) as download_count,
           download_limit,
           case
             when not is_active then 'inactive'
             when expiry_date <= now() then 'expired'
             else 'active'
           end as status
    from public.subscribers
  ) t;

  return json_build_object('success', true, 'data', v_list);
end;
$$;

-- ============================================================
-- 7. LOGIN & SESSION UPDATE - download info bhi return kare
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
      'start_date', v_user.start_date,
      'download_count', coalesce(v_user.download_count, 0),
      'download_limit', v_user.download_limit
    )
  );
end;
$$;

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
    'display_name', v_user.display_name,
    'download_count', coalesce(v_user.download_count, 0),
    'download_limit', v_user.download_limit
  );
end;
$$;

-- ============================================================
-- 8. ADD SUBSCRIBER UPDATE - download_limit parameter add
-- ============================================================
create or replace function public.admin_add_subscriber(
  p_admin_key text,
  p_username text,
  p_password text,
  p_display_name text default '',
  p_plan text default 'monthly',
  p_price_paid integer default 0,
  p_months integer default 1,
  p_download_limit integer default null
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

  insert into public.subscribers (username, password, display_name, plan, price_paid, expiry_date, download_limit)
  values (
    lower(trim(p_username)),
    p_password,
    coalesce(p_display_name, ''),
    p_plan,
    p_price_paid,
    now() + (p_months || ' months')::interval,
    p_download_limit
  )
  returning id into v_id;

  return json_build_object('success', true, 'id', v_id);
exception when unique_violation then
  return json_build_object('success', false, 'error', 'Yeh username pehle se maujood hai');
end;
$$;

-- ============================================================
-- 9. PERMISSIONS
-- ============================================================
grant execute on function public.check_download(text) to anon, authenticated;
grant execute on function public.get_download_status(text) to anon, authenticated;
grant execute on function public.admin_set_download_limit(text, uuid, integer) to anon, authenticated;
grant execute on function public.admin_reset_download_count(text, uuid) to anon, authenticated;
grant execute on function public.admin_add_subscriber(text, text, text, text, text, integer, integer, integer) to anon, authenticated;

-- ============================================================
-- EXAMPLE: testuser ko 25 downloads ki limit lagayein
-- ============================================================
-- update public.subscribers set download_limit = 25 where username = 'testuser';

-- ============================================================
-- DONE! Ab app.html aur admin.html bhi update karein
-- ============================================================
