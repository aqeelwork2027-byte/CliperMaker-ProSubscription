-- ============================================================
-- TESTUSER FIX - Supabase SQL Editor mein run karein
-- ============================================================
-- testuser ko 1 month subscription aur 25 download limit set kare
-- ============================================================

update public.subscribers
set expiry_date = now() + interval '1 month',
    start_date = now(),
    price_paid = 1000,
    plan = 'monthly',
    download_limit = 25,
    download_count = 0
where username = 'testuser';
