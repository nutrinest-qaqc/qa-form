-- D2 phan 5c: nap du lieu gia vao hai project thu. Moi truong REAL luon tu choi; noi dung du lieu khong nam trong kho ma.

create function public.qaf_fake_load(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare
  u integer := need('core.manage_accounts'); t text; g text; k record; x jsonb; o jsonb := '{}'; n integer; m integer; c text;
  tabs constant text[] := array(select z from unnest(core_tables()) z where z !~ '^(auth_|user_)');                 -- tai khoan va quyen khong nap theo duong nay
begin
  perform need_core();
  if not exists (select 1 from qaf_environment where environment = 'FAKE' and stage = 'TEST') then perform refuse('Chỉ Database thử nghiệm mới nạp được dữ liệu giả.', 'NOT_ALLOWED'); end if;
  if jsonb_typeof(p -> 'tables') is distinct from 'object' or exists (select 1 from jsonb_object_keys(p -> 'tables') z where z <> all(tabs)) then perform refuse('Tệp không phải là tệp dữ liệu giả của QA-FORM.'); end if;
  if exists (select 1 from jsonb_array_elements(p -> 'tables' -> 'master_item') z where z ->> 'type_prefix' not in ('PAR') and position('FAKE' in z ->> 'name') = 0) then perform refuse('Tệp có danh mục không ghi chữ FAKE nên không được nạp.'); end if;
  -- Quy tac soan va phat hanh da chay o noi lap ra tep; o day chi chep ket qua. Trigger ghi goi dong bo van bat.
  for k in select c1.relname::text as tab, tg.tgname::text as trg from pg_trigger tg join pg_class c1 on c1.oid = tg.tgrelid where c1.relnamespace = 'qaf'::regnamespace and c1.relname = any(tabs) and not tg.tgisinternal and tg.tgenabled <> 'D' and tg.tgname not in ('trg_core_lock', 'trg_zz_core_note') loop
    execute format('alter table %I disable trigger %I', k.tab, k.trg); o := jsonb_set(o, array['_' || k.tab || '.' || k.trg], '[]');
  end loop;
  set constraints all deferred;
  foreach t in array tabs loop
    n := 0;
    for x in select v from jsonb_array_elements(coalesce(p -> 'tables' -> t, '[]')) v loop
      -- Nguoi tao, nguoi duyet trong tep la tai khoan gia tren may: o day ghi nguoi nap.
      for c in select a.attname from pg_constraint q join pg_attribute a on a.attrelid = q.conrelid and a.attnum = any(q.conkey) where q.conrelid = ('qaf.' || t)::regclass and q.contype = 'f' and q.confrelid = 'qaf.auth_user'::regclass loop
        if x -> c is not null and x -> c <> 'null' then x := x || jsonb_build_object(c, u); end if;
      end loop;
      if x ? 'contributors' then x := x || jsonb_build_object('contributors', jsonb_build_array(u)); end if;
      execute format('select count(*) from qaf.%I t join jsonb_populate_record(null::qaf.%I, $1) n on %s', t, t, (select string_agg(format('t.%I = n.%I', z, z), ' and ') from unnest(core_key(t)) z)) into m using x;
      if m = 0 then perform core_put(t, 'P', x); n := n + 1; end if;                                                  -- dong da co thi giu nguyen
    end loop;
    if n > 0 then o := o || jsonb_build_object(t, n); end if;
  end loop;
  set constraints all immediate;
  for g in select z from jsonb_object_keys(o) z where starts_with(z, '_') loop
    execute format('alter table %I enable trigger %I', split_part(substr(g, 2), '.', 1), split_part(g, '.', 2)); o := o - g;
  end loop;
  for k in select table_name::text as t, column_name::text as c from information_schema.columns where table_schema = 'qaf' and is_identity = 'YES' and table_name = any(tabs) loop
    execute format('select coalesce(max(%I), 0) + 1 from qaf.%I', k.c, k.t) into m;
    execute format('alter table qaf.%I alter column %I restart with %s', k.t, k.c, m);
  end loop;
  perform audit(u, 'LOAD_FAKE', 'core', 'fake', null, o);
  return o;
end $$;
revoke all on function public.qaf_fake_load(jsonb) from public, anon;
grant execute on function public.qaf_fake_load(jsonb) to authenticated;
