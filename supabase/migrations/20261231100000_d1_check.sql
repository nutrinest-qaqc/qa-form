-- D1: kiem tra dieu kien hai Database dung chung. Chi co bang gia, khong co nghiep vu.
-- Cung mot tep nay chay tren ca DB01 va DB02. Bang nam trong schema d1, khong mo qua API.

create schema d1;
revoke all on schema d1 from public;

create table d1.setting (
  id        boolean primary key default true check (id),
  db_code   text not null check (db_code in ('DB01', 'DB02')),
  issuer    text not null,
  limit_mb  integer not null default 500 check (limit_mb > 0),
  mode      text not null default 'OPEN' check (mode in ('OPEN', 'NO_NEW', 'READ_ONLY'))
);

create table d1.app_user (
  user_id  uuid primary key,
  active   boolean not null default true
);

create table d1.day_counter (
  day      date primary key,
  last_no  integer not null check (last_no between 1 and 499999)
);

create table d1.sample (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique,
  note        text not null check (length(note) between 1 and 200),
  created_by  uuid not null references d1.app_user,
  request_id  uuid not null,
  created_at  timestamptz not null default clock_timestamp(),
  unique (created_by, request_id)
);

alter table d1.setting enable row level security;
alter table d1.app_user enable row level security;
alter table d1.day_counter enable row level security;
alter table d1.sample enable row level security;

-- Chay bang tay trong SQL Editor, moi Database mot lan.
create function d1.setup(p_db text, p_db01_url text, p_user uuid) returns text
language plpgsql set search_path = '' as $$
begin
  insert into d1.setting (db_code, issuer)
  values (p_db, rtrim(p_db01_url, '/') || '/auth/v1')
  on conflict (id) do update set db_code = excluded.db_code, issuer = excluded.issuer;
  insert into d1.app_user (user_id) values (p_user)
  on conflict (user_id) do update set active = true;
  return p_db || ' da san sang';
end $$;

-- Chi nhan nguoi do DB01 cap dang nhap va co trong danh sach cua Database nay.
create function d1.require_user() returns uuid
language plpgsql stable set search_path = '' as $$
declare
  v_claims jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  v_user uuid;
begin
  if not exists (select 1 from d1.setting s where s.issuer = v_claims ->> 'iss') then
    raise exception 'ISSUER_NOT_ALLOWED' using errcode = '42501';
  end if;
  select u.user_id into v_user from d1.app_user u
   where u.user_id::text = v_claims ->> 'sub' and u.active;
  if v_user is null then
    raise exception 'USER_NOT_ALLOWED' using errcode = '42501';
  end if;
  return v_user;
end $$;

create function d1.used_pct() returns numeric
language sql stable set search_path = '' as $$
  select round(pg_database_size(current_database()) / 1048576.0 * 100 / s.limit_mb, 1) from d1.setting s
$$;

create function public.d1_health() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform d1.require_user();
  return (
    select jsonb_build_object(
      'db', s.db_code, 'mode', s.mode, 'limit_mb', s.limit_mb,
      'size_mb', round(pg_database_size(current_database()) / 1048576.0, 1),
      'used_pct', d1.used_pct(),
      'can_create', s.mode = 'OPEN' and d1.used_pct() < 85,
      'total', (select count(*) from d1.sample),
      'server_version', current_setting('server_version'),
      'extensions', (select coalesce(jsonb_agg(e.name order by e.name), '[]') from pg_catalog.pg_available_extensions e
                      where e.name in ('btree_gist', 'pg_cron', 'pg_net', 'pgcrypto', 'postgres_fdw')))
    from d1.setting s);
end $$;

create function public.d1_create(p_request uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := d1.require_user();
  v_day date := (clock_timestamp() at time zone 'Asia/Ho_Chi_Minh')::date;
  v_set d1.setting;
  v_no integer;
  v_row d1.sample;
begin
  select * into v_set from d1.setting;
  -- Khoa theo nguoi va ma yeu cau: gui lai cung yeu cau thi tra ve phieu cu.
  perform pg_advisory_xact_lock(hashtextextended(v_user::text || p_request::text, 0));
  select * into v_row from d1.sample where created_by = v_user and request_id = p_request;
  if found then
    return jsonb_build_object('db', v_set.db_code, 'code', v_row.code, 'repeated', true);
  end if;
  if v_set.mode <> 'OPEN' then
    raise exception 'DB_CLOSED' using errcode = 'P0001';
  end if;
  if d1.used_pct() >= 85 then
    raise exception 'DB_FULL' using errcode = 'P0001';
  end if;
  insert into d1.day_counter as c (day, last_no) values (v_day, 1)
  on conflict (day) do update set last_no = c.last_no + 1
  returning last_no into v_no;
  if v_set.db_code = 'DB02' then
    v_no := v_no + 500000;
  end if;
  insert into d1.sample (code, note, created_by, request_id)
  values ('THU-' || to_char(v_day, 'YYYYMMDD') || '-' || lpad(v_no::text, 6, '0'), p_note, v_user, p_request)
  returning * into v_row;
  return jsonb_build_object('db', v_set.db_code, 'code', v_row.code, 'repeated', false);
end $$;

create function public.d1_list(p_limit integer default 20) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform d1.require_user();
  return jsonb_build_object(
    'total', (select count(*) from d1.sample),
    'rows', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc, x.code desc), '[]')
               from (select code, note, created_at from d1.sample
                      order by created_at desc, code desc
                      limit least(greatest(p_limit, 1), 100)) x));
end $$;

revoke all on all tables in schema d1 from public, anon, authenticated;
revoke all on all functions in schema d1 from public, anon, authenticated;
revoke all on function public.d1_health(), public.d1_create(uuid, text), public.d1_list(integer) from public, anon;
grant execute on function public.d1_health(), public.d1_create(uuid, text), public.d1_list(integer) to authenticated;
