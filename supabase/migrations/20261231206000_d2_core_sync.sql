-- D2 phan 5b: danh muc, bieu mau, tieu chuan, AQL, tai khoan duoc sua o DB01 va chep sang DB02.
-- DB01 ghi moi lan luu thanh mot goi co so thu tu, trong cung giao dich. DB02 tu goi DB01 lay goi con thieu va ap dung dung thu tu, tron goi.
-- Khoa giua hai Database sinh trong may chu khi quan tri ghep doi; khong di qua trinh duyet, khong nam trong ma nguon.

-- ---------------------------------------------------------------- DB01: ghi goi thay doi
create table qaf.core_head (only_row boolean primary key default true check (only_row), no bigint not null default 0);
insert into qaf.core_head default values;
create table qaf.core_change (
  seq  bigint generated always as identity primary key,
  no   bigint not null,
  at   timestamptz not null default clock_timestamp(),
  tab  text not null,
  op   text not null check (op in ('P', 'D')),            -- P: dat dong nhu sau, D: bo dong
  data jsonb not null
);
create index core_change_no on qaf.core_change (no, seq);

-- Giu cho truoc khi khoa bat ky dong nao: cac giao dich sua danh muc lan luot nhau, nen so goi theo dung thu tu hoan tat va khong co lo hong.
create function qaf.qaf_core_lock() returns trigger language plpgsql set search_path to qaf, pg_temp as $$ begin perform 1 from core_head for update; return null; end $$;
create function qaf.qaf_core_note() returns trigger language plpgsql set search_path to qaf, pg_temp set timezone to 'UTC' as $$
declare v text := current_setting('qaf.core_pkg', true); n bigint;
begin
  if tg_op = 'UPDATE' and to_jsonb(old) = to_jsonb(new) then return null; end if;
  if split_part(coalesce(v, ''), ':', 1) = txid_current()::text then n := split_part(v, ':', 2)::bigint;
  else
    update core_head h set no = h.no + 1 returning h.no into n;
    perform set_config('qaf.core_pkg', txid_current() || ':' || n, true);
  end if;
  insert into core_change (no, tab, op, data) values (n, tg_table_name, case tg_op when 'DELETE' then 'D' else 'P' end, case tg_op when 'DELETE' then to_jsonb(old) else to_jsonb(new) end);
  return null;
end $$;
do $$
declare t text; v_copy boolean := exists (select 1 from qaf.db_setting where db_code = 'DB02');
begin
  foreach t in array qaf.core_tables() loop
    execute format('create trigger trg_core_lock before insert or update or delete on qaf.%I for each statement execute function qaf.qaf_core_lock()', t);
    execute format('create trigger trg_zz_core_note after insert or update or delete on qaf.%I for each row execute function qaf.qaf_core_note()', t);
    if v_copy then execute format('alter table qaf.%I disable trigger trg_core_lock', t); execute format('alter table qaf.%I disable trigger trg_zz_core_note', t); end if;
  end loop;
end $$;

-- Khoa ngoai phai hoan duoc den cuoi goi, vi mot goi co the dat dong con truoc dong cha. Binh thuong van kiem ngay nhu cu.
do $$
declare k record;
begin
  for k in select conrelid::regclass as t, conname from pg_constraint where contype = 'f' and not condeferrable and connamespace = 'qaf'::regnamespace loop
    execute format('alter table %s alter constraint %I deferrable initially immediate', k.t, k.conname);
  end loop;
end $$;

-- ---------------------------------------------------------------- Chung cho hai ben
create function qaf.core_columns(p_tab text) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array_agg(a.attname::text order by a.attnum) from pg_attribute a where a.attrelid = ('qaf.' || quote_ident(p_tab))::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' $$;
create function qaf.core_key(p_tab text) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array_agg(a.attname::text order by a.attnum) from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey) where i.indrelid = ('qaf.' || quote_ident(p_tab))::regclass and i.indisprimary $$;
-- Hai Database phai cung cau truc thi moi chep.
create function qaf.core_schema() returns text language sql stable set search_path to qaf, pg_temp as $$
  select md5(string_agg(t || ':' || a.attname || ':' || format_type(a.atttypid, a.atttypmod), ',' order by t, a.attname)) from unnest(core_tables()) t join pg_attribute a on a.attrelid = ('qaf.' || quote_ident(t))::regclass and a.attnum > 0 and not a.attisdropped $$;
-- Dau van tay tung bang de so noi dung that.
create function qaf.core_digest() returns jsonb language plpgsql stable set search_path to qaf, pg_temp set timezone to 'UTC' as $$
declare t text; o jsonb := '{}'; h text;
begin
  foreach t in array core_tables() loop
    execute format('select count(*) || '':'' || coalesce(md5(string_agg(x.j, '','' order by x.j)), '''') from (select md5(to_jsonb(z)::text) as j from qaf.%I z) x', t) into h;
    o := o || jsonb_build_object(t, h);
  end loop;
  return o;
end $$;

-- ---------------------------------------------------------------- DB01: tra goi cho DB02
create table qaf.sync_peer (only_row boolean primary key default true check (only_row), secret_sha256 text not null, paired_at timestamptz not null default now(), paired_by integer not null, last_no bigint, last_seen timestamptz);

create function public.qaf_sync_pair(p_secret text) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.manage_accounts');
begin
  perform need_core();
  if length(coalesce(p_secret, '')) < 60 then perform refuse('Khóa ghép đôi không hợp lệ.'); end if;
  insert into sync_peer as p (secret_sha256, paired_by) values (encode(sha256(convert_to(p_secret, 'UTF8')), 'hex'), u)
  on conflict (only_row) do update set secret_sha256 = excluded.secret_sha256, paired_by = u, paired_at = now(), last_no = null, last_seen = null;
  perform audit(u, 'PAIR', 'core_sync', 'DB02');
  return jsonb_build_object('source', (select instance_id from qaf_environment));
end $$;

-- p {secret, after, full, digest}. Mot cau tra loi la mot thoi diem duy nhat cua DB01.
create function public.qaf_sync_out(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set timezone to 'UTC' set statement_timeout to '60s' as $$
declare v_after bigint := (p ->> 'after')::bigint; o jsonb; t text; rows_ jsonb; tabs jsonb := '{}';
begin
  if not exists (select 1 from sync_peer where secret_sha256 = encode(sha256(convert_to(coalesce(p ->> 'secret', ''), 'UTF8')), 'hex')) or not exists (select 1 from db_setting where db_code = 'DB01') then
    perform refuse('Không có quyền lấy danh mục.', 'NOT_ALLOWED');
  end if;
  o := jsonb_build_object('source', (select instance_id from qaf_environment), 'schema', core_schema(), 'head', (select no from core_head));
  if coalesce((p ->> 'full')::boolean, false) then
    foreach t in array core_tables() loop
      execute format('select coalesce(jsonb_agg(to_jsonb(z)), ''[]'') from qaf.%I z', t) into rows_;
      tabs := tabs || jsonb_build_object(t, rows_);
    end loop;
    o := o || jsonb_build_object('full', tabs, 'digest', core_digest());
  else
    o := o || jsonb_build_object('packages', (select coalesce(jsonb_agg(jsonb_build_object('no', k.no, 'sha', encode(sha256(convert_to(k.lines::text, 'UTF8')), 'hex'), 'lines', k.lines) order by k.no), '[]') from (
      select c.no, jsonb_agg(jsonb_build_array(c.tab, c.op, c.data) order by c.seq) as lines, sum(count(*)) over (order by c.no) - count(*) as before from core_change c where c.no > v_after and c.no <= v_after + 50 group by c.no) k where k.before < 3000));
    if coalesce((p ->> 'digest')::boolean, false) then o := o || jsonb_build_object('digest', core_digest()); end if;
  end if;
  return o;
end $$;

-- ---------------------------------------------------------------- DB02: nhan goi
create table qaf.sync_state (
  only_row    boolean primary key default true check (only_row),
  peer_key    text,                        -- khoa cong khai cua DB01, chi de goi duoc cong API
  secret      text,                        -- khoa ghep doi, khong bao gio tra ra ngoai
  source      uuid,                        -- dung DB01 da ghep
  applied     bigint,                      -- da ap dung den goi so may; trong: chua chep lan nao
  head        bigint,
  last_try    timestamptz,
  last_ok     timestamptz,
  compared_at timestamptz,
  error       text,
  blocked     boolean not null default false,   -- loi noi dung: ngung nhan phieu moi o day cho den khi khoi
  tries       integer not null default 0
);
insert into qaf.sync_state default values;
create table qaf.sync_log (id bigint generated always as identity primary key, at timestamptz not null default clock_timestamp(), kind text not null, from_no bigint, to_no bigint, lines integer, ok boolean not null, note text);

create function qaf.core_put(p_tab text, p_op text, p_data jsonb) returns void language plpgsql set search_path to qaf, pg_temp set timezone to 'UTC' as $$
declare c text[]; k text[]; l text; s text;
begin
  if not p_tab = any(core_tables()) then raise exception 'BAD_TABLE %', p_tab; end if;
  k := core_key(p_tab);
  if p_op = 'D' then
    execute format('delete from qaf.%I t using jsonb_populate_record(null::qaf.%I, $1) n where %s', p_tab, p_tab, (select string_agg(format('t.%I = n.%I', x, x), ' and ') from unnest(k) x)) using p_data;
    return;
  end if;
  c := core_columns(p_tab); l := (select string_agg(quote_ident(x), ', ' order by n) from unnest(c) with ordinality q(x, n));
  s := (select string_agg(format('%I = excluded.%I', x, x), ', ') from unnest(c) x where x <> all(k));
  execute format('insert into qaf.%I (%s) overriding system value select %s from jsonb_populate_record(null::qaf.%I, $1) on conflict (%s) do %s', p_tab, l, l, p_tab, (select string_agg(quote_ident(x), ', ') from unnest(k) x),
    case when s is null then 'nothing' else 'update set ' || s end) using p_data;
end $$;

create function qaf.sync_fail(p_kind text, p_note text, p_block boolean, p_at bigint default null) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  -- Cung mot loi lap lai chi dem them so lan, khong ghi them dong.
  if (select error from sync_state) is distinct from p_note then insert into sync_log (kind, from_no, to_no, ok, note) select p_kind, applied, p_at, false, p_note from sync_state; end if;
  update sync_state set error = p_note, blocked = blocked or p_block, tries = tries + 1;
end $$;

-- Ap dung mot cau tra loi cua DB01. Tra ve true neu con nua. Moi goi tron ven hoac khong gi ca; gap goi loi thi dung lai o do.
create function qaf.sync_take(a jsonb) returns boolean language plpgsql set search_path to qaf, pg_temp as $$
declare s sync_state; k record; x record; t text; v_msg text; n integer; v_from bigint; bad text;
begin
  select * into s from sync_state for update;
  if a ->> 'source' is distinct from s.source::text then perform sync_fail('CHECK', 'Danh mục không đến từ DB01 đã ghép đôi. Hãy ghép đôi lại.', true); return false; end if;
  if a ->> 'schema' is distinct from core_schema() then perform sync_fail('CHECK', 'Hai Database chưa cùng phiên bản phần mềm. Sẽ thử lại.', false); return false; end if;
  update sync_state set head = (a ->> 'head')::bigint;
  if a ? 'full' then
    begin
      perform set_config('qaf.core_sync', txid_current()::text, true);
      set constraints all deferred;
      n := 0;
      foreach t in array core_tables() loop execute format('delete from qaf.%I', t); end loop;
      foreach t in array core_tables() loop
        for x in select v from jsonb_array_elements(a -> 'full' -> t) v loop perform core_put(t, 'P', x.v); n := n + 1; end loop;
      end loop;
      set constraints all immediate;
      if core_digest() <> a -> 'digest' then raise exception 'Nội dung sau khi chép không giống DB01'; end if;
      perform set_config('qaf.core_sync', '', true);
    exception when others then
      get stacked diagnostics v_msg = message_text;
      perform sync_fail('FULL', 'Không chép được toàn bộ danh mục: ' || v_msg, true); return false;
    end;
    insert into sync_log (kind, from_no, to_no, lines, ok) values ('FULL', s.applied, (a ->> 'head')::bigint, n, true);
    update sync_state set applied = (a ->> 'head')::bigint, compared_at = clock_timestamp(), last_ok = clock_timestamp(), error = null, blocked = false, tries = 0;
    return false;
  end if;
  if s.applied is null then perform sync_fail('CHECK', 'Chưa chép danh mục lần đầu.', true); return false; end if;
  if (a ->> 'head')::bigint < s.applied then perform sync_fail('CHECK', format('DB01 đang ở gói %s, thấp hơn gói %s đã nhận: DB01 có thể vừa được khôi phục bản cũ. Hãy kiểm tra rồi chép lại toàn bộ.', a ->> 'head', s.applied), true); return false; end if;
  v_from := s.applied; n := 0;
  for k in select (v ->> 'no')::bigint as no, v ->> 'sha' as sha, v -> 'lines' as lines from jsonb_array_elements(a -> 'packages') with ordinality q(v, o) order by o loop
    continue when k.no <= s.applied;                                           -- goi da nhan roi: bo qua
    begin
      if k.no <> s.applied + 1 then raise exception 'thiếu gói %', s.applied + 1; end if;
      if encode(sha256(convert_to(k.lines::text, 'UTF8')), 'hex') is distinct from k.sha then raise exception 'nội dung bị sai lệch khi truyền'; end if;
      perform set_config('qaf.core_sync', txid_current()::text, true);
      set constraints all deferred;
      for x in select v from jsonb_array_elements(k.lines) with ordinality q(v, o) order by o loop perform core_put(x.v ->> 0, x.v ->> 1, x.v -> 2); n := n + 1; end loop;
      set constraints all immediate;
      perform set_config('qaf.core_sync', '', true);
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_msg := format('Gói %s không áp dụng được: %s', k.no, v_msg);
    end;
    exit when v_msg is not null;
    s.applied := k.no;
  end loop;
  if s.applied > v_from then
    insert into sync_log (kind, from_no, to_no, lines, ok) values ('PACKAGES', v_from, s.applied, n, true);
    update sync_state set applied = s.applied;
  end if;
  if v_msg is not null then perform sync_fail('PACKAGES', v_msg, true, s.applied + 1); return false; end if;
  if a ? 'digest' and s.applied = (a ->> 'head')::bigint then
    select string_agg(d.key, ', ' order by d.key) into bad from jsonb_each(core_digest()) d where d.value is distinct from a -> 'digest' -> d.key;
    update sync_state set compared_at = clock_timestamp();
    if bad is not null then perform sync_fail('COMPARE', 'Danh mục hai Database khác nhau ở bảng: ' || bad || '. Hãy chép lại toàn bộ.', true); return false; end if;
    if s.error is not null then insert into sync_log (kind, from_no, to_no, ok, note) values ('COMPARE', s.applied, s.applied, true, 'Đã khớp trở lại'); end if;
    update sync_state set last_ok = clock_timestamp(), error = null, blocked = false, tries = 0;
    return false;
  end if;
  -- Loi so sanh chi het khi so lai thay khop; loi khac het khi nhan duoc goi.
  update sync_state set last_ok = clock_timestamp(), error = case when s.error like 'Danh mục hai Database khác nhau%' then s.error end, blocked = coalesce(s.error like 'Danh mục hai Database khác nhau%', false), tries = 0;
  return s.applied < (a ->> 'head')::bigint;
end $$;

-- Goi ham cua DB01 qua duong API, tu may chu den may chu.
create function qaf.sync_fetch(p_fn text, p_body jsonb, p_bearer text default null) returns jsonb language plpgsql set search_path to qaf, extensions, pg_temp as $$
declare st integer; body text; j jsonb; u text := (select replace(issuer, '/auth/v1', '') from db_setting) || '/rest/v1/rpc/' || p_fn; k text := (select peer_key from sync_state); v text;
begin
  perform http_set_curlopt('CURLOPT_TIMEOUT_MS', case when (p_body ->> 'full')::boolean then '20000' else '8000' end);
  execute 'select r.status, r.content from http((''POST'', $1, array[http_header(''apikey'', $2)] || case when $3 is null then array[]::http_header[] else array[http_header(''Authorization'', $3)] end, ''application/json'', $4)::http_request) r' into st, body using u, k, p_bearer, p_body::text;
  begin j := body::jsonb; exception when others then j := null; end;
  if st <> 200 or j is null then v := coalesce(j ->> 'message', left(body, 200), ''); raise exception 'DB01 trả lời lỗi % %', st, v; end if;
  return j;
end $$;

create function qaf.sync_run(p_full boolean default false, p_compare boolean default false) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare s sync_state; a jsonb; v_msg text; more boolean := true; i integer := 0; cmp boolean;
begin
  if not pg_try_advisory_xact_lock(hashtext('qaf.core_sync')) then return; end if;   -- dang co lan khac chay
  if not exists (select 1 from db_setting where db_code = 'DB02') then return; end if;
  update sync_state set last_try = clock_timestamp() returning * into s;
  if s.secret is null then return; end if;
  p_full := p_full or s.applied is null;
  while more and i < 20 loop
    i := i + 1; v_msg := null;
    cmp := p_compare or s.compared_at is null or s.compared_at < now() - interval '20 hours' or s.error like 'Danh mục hai Database khác nhau%';
    begin
      a := sync_fetch('qaf_sync_out', jsonb_build_object('secret', s.secret, 'after', (select applied from sync_state), 'full', p_full, 'digest', cmp));
    exception when others then
      get stacked diagnostics v_msg = message_text;
    end;
    if v_msg is not null then perform sync_fail('FETCH', 'Không lấy được danh mục từ DB01: ' || v_msg, false); return; end if;
    more := sync_take(a);
  end loop;
end $$;

-- DB02 duoc nhan phieu moi khi danh muc da chep, khong co loi noi dung va lan hoi DB01 thanh cong gan nhat chua qua mot gio.
create function qaf.core_ready() returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select exists (select 1 from db_setting where db_code = 'DB01') or exists (select 1 from sync_state where applied is not null and not blocked and last_ok > now() - interval '1 hour') $$;
create function qaf.qaf_core_ready() returns trigger language plpgsql set search_path to qaf, pg_temp as $$
begin
  if new.revision_no = 1 and not core_ready() then perform refuse('Danh mục của Database này chưa cập nhật xong từ Database chính nên chưa nhận phiếu mới.', 'NO_NEW_RECORDS'); end if;
  return new;
end $$;
create trigger trg_core_ready before insert on qaf.iqc_record for each row execute function qaf.qaf_core_ready();

create function qaf.sync_view(p_log boolean) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('db', d.db_code, 'paired', case d.db_code when 'DB01' then exists (select 1 from sync_peer) else s.secret is not null end, 'no', case d.db_code when 'DB01' then (select no from core_head) else s.applied end, 'head', s.head,
      'ready', core_ready(), 'error', s.error, 'blocked', s.blocked, 'tries', s.tries, 'last_try', s.last_try, 'last_ok', s.last_ok, 'compared_at', s.compared_at)
    || case when p_log then jsonb_build_object('log', (select coalesce(jsonb_agg(to_jsonb(l) order by l.id desc), '[]') from (select * from sync_log order by id desc limit 30) l)) else '{}' end
  from db_setting d, sync_state s $$;

-- Ghep doi: quan tri da dang nhap bam mot lan. Khoa sinh tai DB02 va gui thang sang DB01 cung quyen cua nguoi bam.
-- Chep toan bo lau hon 8 giay mac dinh cua API nen bon ham nap va dong bo co thoi han rieng.
create function public.qaf_sync_start(p_peer_key text) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := need('core.manage_accounts'); v_secret text := replace(gen_random_uuid()::text || gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); a jsonb; v_msg text;
begin
  if not exists (select 1 from db_setting where db_code = 'DB02') then perform refuse('Việc ghép đôi thực hiện tại DB02.'); end if;
  if coalesce(p_peer_key, '') !~ '^[A-Za-z0-9._-]+$' or length(p_peer_key) not between 20 and 400 then perform refuse('Khóa công khai của DB01 không hợp lệ.'); end if;
  update sync_state set peer_key = p_peer_key;
  begin a := sync_fetch('qaf_sync_pair', jsonb_build_object('p_secret', v_secret), current_setting('request.headers', true)::jsonb ->> 'authorization');
  exception when others then get stacked diagnostics v_msg = message_text; end;
  if v_msg is not null then perform refuse('Chưa ghép đôi được với DB01: ' || v_msg); end if;
  update sync_state set secret = v_secret, source = (a ->> 'source')::uuid, error = null, blocked = false;
  perform audit(u, 'PAIR', 'core_sync', 'DB01');
  perform sync_run(true);
  if to_regnamespace('cron') is not null then
    execute $c$select cron.schedule('qaf-core-sync', '*/5 * * * *', 'select qaf.sync_run()')$c$;
    execute $c$select cron.schedule('qaf-cron-log', '15 18 * * *', 'delete from cron.job_run_details where end_time < now() - interval ''7 days''')$c$;   -- nhat ky cua bo hen gio, khong phai du lieu QA
  end if;
  return sync_view(true);
end $$;

-- Ai dang nhap cung kich duoc mot lan cap nhat; chep lai toan bo va so sanh ngay thi can quyen quan tri.
create function public.qaf_sync_now(p_mode text default null) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
begin
  perform uid();
  if p_mode is not null then perform need('core.manage_accounts'); end if;
  -- Nguoi quan ly tai khoan vua doi quyen hoac khoa ai do: khong duoc cho. Nguoi khac thi toi da mot lan moi 5 giay.
  if p_mode is not null or has_perm(uid(), 'core.manage_accounts') or (select last_try is null or last_try < now() - interval '5 seconds' from sync_state) then perform sync_run(coalesce(p_mode = 'FULL', false), coalesce(p_mode = 'COMPARE', false)); end if;
  return sync_view(p_mode is not null);
end $$;
create function public.qaf_sync_state() returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
begin
  return sync_view(has_perm(uid(), 'core.manage_accounts'));
end $$;

-- Tinh trang Database: them so goi danh muc, de Router khong dua phieu dung danh muc moi vao noi chua co.
create or replace function public.qaf_health() returns jsonb
language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare s db_setting; mb numeric := used_mb(); v text; y jsonb;
begin
  perform uid();
  select * into s from db_setting; y := sync_view(false);
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    execute 'select max(version) from supabase_migrations.schema_migrations' into v;
  end if;
  return jsonb_build_object('db', s.db_code, 'mode', s.mode, 'stage', (select stage from qaf_environment), 'limit_mb', s.limit_mb, 'used_mb', mb,
    'used_pct', round(mb * 100 / s.limit_mb, 1), 'can_create', s.mode = 'OPEN' and mb * 100 / s.limit_mb < 85 and core_ready(),
    'records', (select count(*) from iqc_record where revision_no = 1), 'schema', v, 'core_no', y -> 'no', 'core_ready', y -> 'ready', 'core_error', y -> 'error', 'core_paired', y -> 'paired');
end $$;

-- Phan mo rong chi co tren Supabase; ban thu tren may khong co thi bo qua.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'http') then create extension if not exists http with schema extensions; end if;
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then create extension if not exists pg_cron; end if;
exception when others then raise notice 'extension: %', sqlerrm;
end $$;

alter table qaf.core_head enable row level security; alter table qaf.core_change enable row level security; alter table qaf.sync_peer enable row level security; alter table qaf.sync_state enable row level security; alter table qaf.sync_log enable row level security;
revoke all on all tables in schema qaf from public, anon, authenticated;
revoke all on all sequences in schema qaf from public, anon, authenticated;
revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_sync_pair(text)', 'qaf_sync_start(text)', 'qaf_sync_now(text)', 'qaf_sync_state()', 'qaf_health()'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
revoke all on function public.qaf_sync_out(jsonb) from public;
grant execute on function public.qaf_sync_out(jsonb) to anon;                   -- DB02 goi bang khoa ghep doi, khong co nguoi dang nhap
