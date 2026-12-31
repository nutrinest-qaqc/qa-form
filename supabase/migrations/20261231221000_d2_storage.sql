-- D5: dung luong that cua moi phieu, toc do tang; va nut "gia lap day" chi dung khi Database con o giai doan thu.
-- Khong nhoi du lieu that vao Database: used_mb() cong them mot con so tam, tu het hieu luc sau 10 phut.

create table qaf.trial_fill (
  only_row boolean primary key default true check (only_row),
  mb       numeric not null check (mb >= 0),
  until    timestamptz not null,
  by_user  integer not null
);
alter table qaf.trial_fill enable row level security;

create function qaf.real_mb() returns numeric
language sql stable set search_path to qaf, pg_temp as $$
  select round(sum(pg_database_size(oid)) / 1048576.0, 1) from pg_database where has_database_privilege(oid, 'connect')
$$;
create or replace function qaf.used_mb() returns numeric
language sql stable set search_path to qaf, pg_temp as $$
  select real_mb() + coalesce((select f.mb from trial_fill f, qaf_environment e where e.stage = 'TEST' and f.until > clock_timestamp()), 0)
$$;

-- p {pct}: coi nhu Database da day toi pct % trong 10 phut. Khong co pct: bo gia lap.
create function public.qaf_trial_fill(p jsonb) returns jsonb
language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := uid(); n numeric; lim integer;
begin
  if not is_boss(u) then perform refuse('Chỉ tài khoản Quản trị hệ thống mới giả lập được.', 'NOT_ALLOWED'); end if;
  if (select stage from qaf_environment) is distinct from 'TEST' then perform refuse('Database không còn ở giai đoạn thử nên không giả lập được.'); end if;
  if p ->> 'pct' is not null then
    if p ->> 'pct' !~ '^[0-9]{1,2}$' then perform refuse('Mức giả lập phải là số từ 0 đến 99.'); end if;
    n := (p ->> 'pct')::numeric;
  end if;
  delete from trial_fill where only_row;
  if n is not null then
    select limit_mb into lim from db_setting;
    insert into trial_fill (mb, until, by_user) values (greatest(0, round(lim * n / 100 - real_mb(), 1)), clock_timestamp() + interval '10 minutes', u);
  end if;
  perform audit(u, 'UPDATE', 'trial_fill', (select db_code from db_setting), null, jsonb_build_object('pct', n));
  return public.qaf_health();
end $$;

-- Dung luong theo nhom bang va so phieu lap moi ngay, de tinh mot phieu chiem bao nhieu va bao gio toi 70%.
create function public.qaf_storage() returns jsonb
language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.manage_accounts'); t text; n bigint; b bigint; tabs jsonb := '{}'; rec bigint := 0; k_rec text[] := rec_tables() || array['audit_log'];
begin
  foreach t in array k_rec loop
    execute format('select count(*) from %I', t) into n; b := pg_total_relation_size(('qaf.' || quote_ident(t))::regclass);
    tabs := tabs || jsonb_build_object(t, jsonb_build_array(n, b)); rec := rec + b;
  end loop;
  return jsonb_build_object('db', (select db_code from db_setting), 'limit_mb', (select limit_mb from db_setting), 'real_mb', real_mb(), 'trial_until', (select until from trial_fill where until > clock_timestamp()),
    'record_bytes', rec, 'tables', tabs, 'records', (select count(distinct record_uid) from iqc_record), 'revisions', (select count(*) from iqc_record),
    'qaf_bytes', (select sum(pg_total_relation_size(c.oid)) from pg_class c where c.relnamespace = 'qaf'::regnamespace and c.relkind = 'r'),
    'days', (select coalesce(jsonb_object_agg(d, m), '{}') from (select (created_at at time zone 'Asia/Ho_Chi_Minh')::date as d, count(*) as m from iqc_record where revision_no = 1 and created_at > now() - interval '30 days' group by 1) z));
end $$;

-- Xem truoc doi tieu chuan: chi tieu bi bo liet ke theo thu tu tren phieu cu, khong theo ma.
do $$
declare d text := pg_get_functiondef('qaf.apply_restandard(qaf.iqc_record, bigint)'::regprocedure);
  a text := 'i.indicator_id = x.ind order by i.display_order nulls last, x.ind loop';
  b text := 'i.indicator_id = x.ind left join standard_line ol on ol.version_id = v_old and ol.indicator_id = x.ind order by i.display_order nulls last, ol.display_order, ol.id, x.ind loop';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'apply_restandard: khong thay doan can sua'; end if;
  execute replace(d, a, b);
end $$;

revoke all on all tables in schema qaf from public, anon, authenticated;
revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_trial_fill(jsonb)', 'qaf_storage()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon;';
    execute 'grant execute on function public.' || f || ' to authenticated;';
  end loop;
end $$;
