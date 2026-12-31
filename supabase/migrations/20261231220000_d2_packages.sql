-- D4: sao luu (backup), phuc hoi, goi luu tru (archive), nap lai goi.
-- Database chi tra noi dung; trang Web ghep, nen, ma hoa thanh tep ngay tai may nguoi dung. Khong luu tep nao o may chu.
-- Database chi giu khoa cong khai. Khoa mo goi nam trong tep do Owner cat, khong bao gio gui len day.
-- Dong du lieu di duoi dang chu (text) de trinh duyet khong lam doi so: 1.50 van la 1.50.

create table qaf.pack_key (
  key_id     text primary key check (key_id ~ '^[0-9a-f]{16}$'),
  use        text not null check (use in ('BACKUP', 'ARCHIVE')),
  public_key jsonb not null,
  created_by integer not null references qaf.auth_user (id) deferrable initially immediate,
  created_at timestamptz not null default clock_timestamp(),
  retired_at timestamptz
);
create unique index pack_key_now on qaf.pack_key (use) where retired_at is null;
create table qaf.pack_log (
  pack_id    uuid primary key,
  kind       text not null check (kind in ('BACKUP', 'ARCHIVE')),
  key_id     text not null,
  made_by    text not null,
  made_at    timestamptz not null default clock_timestamp(),
  base       uuid,                                 -- backup phan thay doi: ban toan bo lam goc; phuc hoi can dung hai tep nay. Trong: toan bo
  starts     jsonb not null,                       -- {DB01: luc bat dau doc, DB02: ...}: ban phan thay doi tinh tu day
  scope      jsonb not null,
  counts     jsonb not null,
  bytes      bigint not null check (bytes > 0),
  sha256     text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  seconds    numeric,
  checked_by text,                                 -- nguoi dung da chon lai dung tep nay tu noi cat giu
  checked_at timestamptz
);
create table qaf.load_state (
  pack_id    uuid primary key,
  source     uuid not null,                        -- instance_id cua Database trong ban sao luu
  state      text not null check (state in ('OPEN', 'DONE')),
  started_by text not null,
  started_at timestamptz not null default clock_timestamp(),
  done_at    timestamptz
);
alter table qaf.pack_key enable row level security; alter table qaf.pack_log enable row level security; alter table qaf.load_state enable row level security;

-- ---------------------------------------------------------------- Quyen
create function qaf.patch(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare d text := pg_get_functiondef(p_fn); n integer := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
begin
  if n <> 1 then raise exception 'patch %: doan cu co % lan', p_fn, n; end if;
  execute replace(d, p_old, p_new);
end $$;
do $$
declare d text; log_line constant text := '  perform audit(u, ''EXPORT'', ''iqc_record'', record_label(r.record_code, r.revision_no), null, jsonb_build_object(''format'', ''export '' || p_format));' || chr(10);
begin
  if not exists (select 1 from qaf.db_setting where db_code = 'DB02') then            -- DB02 nhan theo goi dong bo
    insert into qaf.auth_permission (code, label) values ('core.backup_data', 'Sao lưu, phục hồi dữ liệu và tạo khóa'), ('iqc.export_archive', 'Tạo gói lưu trữ hồ sơ'), ('iqc.import_archive', 'Nạp lại hồ sơ từ gói lưu trữ');
    insert into qaf.auth_group (id, name, label) values (23, 'QAF_BACKUP', 'Sao lưu, phục hồi và nạp gói lưu trữ (chỉ giao cho Quản trị hệ thống)'), (24, 'QAF_ARCHIVE', 'Tạo gói lưu trữ hồ sơ để đọc ngoại tuyến');
    insert into qaf.auth_group_permissions select 23, code from qaf.auth_permission where code ~ '\.view_' and code <> 'iqc.view_uat_records' or code in ('core.backup_data', 'iqc.export_archive', 'iqc.import_archive');
    insert into qaf.auth_group_permissions select 24, code from qaf.auth_permission where code ~ '\.view_' and code <> 'iqc.view_uat_records' or code = 'iqc.export_archive';
  end if;
  perform qaf.patch('public.qaf_account_save(jsonb)', 'if now_ -> ''groups'' ? ''QAF_DATA_DELETE'' and not now_ -> ''groups'' ? ''QAF_ADMIN'' then perform refuse(''Quyền xóa dữ liệu chỉ giao cho tài khoản có vai trò Quản trị hệ thống.''); end if;',
    'if (now_ -> ''groups'' ?| array[''QAF_DATA_DELETE'', ''QAF_BACKUP'']) and not now_ -> ''groups'' ? ''QAF_ADMIN'' then perform refuse(''Quyền xóa, sao lưu và phục hồi dữ liệu chỉ giao cho tài khoản có vai trò Quản trị hệ thống.''); end if;');
  -- Noi dung tep cua mot phieu: tach khoi buoc ghi nhat ky de goi luu tru dung lai dung noi dung nay.
  d := pg_get_functiondef('public.qaf_record_export(bigint, text)'::regprocedure);
  if (length(d) - length(replace(d, log_line, ''))) <> length(log_line) or position('FUNCTION public.qaf_record_export(' in d) = 0 then raise exception 'qaf_record_export da khac'; end if;
  execute replace(replace(replace(d, log_line, ''), 'FUNCTION public.qaf_record_export(', 'FUNCTION qaf.record_file('), 'SECURITY DEFINER', '');
end $$;
create or replace function qaf.top_groups(p jsonb) returns text[] language sql immutable set search_path to '' as $$
  select array(select x from jsonb_array_elements_text(coalesce(p -> 'groups', '[]')) x where x in ('QAF_ADMIN', 'QAF_DATA_DELETE', 'QAF_BACKUP') order by 1) $$;
create or replace function public.qaf_record_export(p_id bigint, p_format text) returns jsonb language plpgsql volatile security definer set search_path to qaf, pg_temp as $$
declare o jsonb := record_file(p_id, p_format);
begin
  perform audit(uid(), 'EXPORT', 'iqc_record', o ->> 'label', null, jsonb_build_object('format', 'export ' || p_format));
  return o;
end $$;
drop function qaf.patch(regprocedure, text, text);

-- ---------------------------------------------------------------- Mot phieu tron ven: moi Revision va moi dong con
create function qaf.rec_tables() returns text[] language sql immutable set search_path to '' as $$
  select array['iqc_record', 'iqc_record_lot', 'iqc_sampling_applied', 'iqc_indicator_result', 'iqc_sample_result', 'iqc_condition_result', 'iqc_conclusion', 'record_confirmation', 'record_status_history', 'iqc_draft_change'] $$;
-- p_audit: kem nhat ky cua phieu (goi luu tru). Backup doc nhat ky rieng, tron bang.
create function qaf.rec_raw(p_uid uuid, p_audit boolean) returns jsonb language sql stable set search_path to qaf, pg_temp set timezone to 'UTC' as $$
  with i as materialized (select id, record_label(record_code, revision_no) as label from iqc_record where record_uid = p_uid)
  select jsonb_build_object(
    'iqc_record', (select coalesce(jsonb_agg(to_jsonb(x) order by x.revision_no), '[]') from iqc_record x where x.record_uid = p_uid),
    'iqc_record_lot', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from iqc_record_lot x where x.record_id in (select id from i)),
    'iqc_sampling_applied', (select coalesce(jsonb_agg(to_jsonb(x) order by x.record_id, x.indicator_id), '[]') from iqc_sampling_applied x where x.record_id in (select id from i)),
    'iqc_indicator_result', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from iqc_indicator_result x where x.record_id in (select id from i)),
    'iqc_sample_result', (select coalesce(jsonb_agg(to_jsonb(x) order by x.indicator_result_id, x.sample_no), '[]') from iqc_sample_result x where x.indicator_result_id in (select y.id from iqc_indicator_result y where y.record_id in (select id from i))),
    'iqc_condition_result', (select coalesce(jsonb_agg(to_jsonb(x) order by x.record_id, x.condition_code collate "C"), '[]') from iqc_condition_result x where x.record_id in (select id from i)),
    'iqc_conclusion', (select coalesce(jsonb_agg(to_jsonb(x) order by x.record_id), '[]') from iqc_conclusion x where x.record_id in (select id from i)),
    'record_confirmation', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from record_confirmation x where x.record_id in (select id from i)),
    'record_status_history', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from record_status_history x where x.record_id in (select id from i)),
    'iqc_draft_change', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from iqc_draft_change x where x.record_id in (select id from i)))
    || case when p_audit then jsonb_build_object('audit_log', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from audit_log x where x.entity = 'iqc_record' and x.entity_id in (select label from i))) else '{}' end $$;
create function qaf.sha(t text) returns text language sql immutable set search_path to '' as $$ select encode(sha256(convert_to(t, 'UTF8')), 'hex') $$;
-- Dau cua phan da khoa, tung Revision: {"1": dau, "2": dau}. Bo nhung cot chi doi khi Revision moi thay the ban cu, va bo lich su, nhat ky (chi them, khong sua).
create function qaf.rec_marks(p jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_object_agg(r.v ->> 'revision_no', sha(jsonb_build_array(r.v - 'status' - 'updated_at' - 'updated_by' - 'row_version',
      (select jsonb_object_agg(t.t, (select coalesce(jsonb_agg(c.v order by c.n), '[]') from jsonb_array_elements(p -> t.t) with ordinality c(v, n) where c.v -> 'record_id' = r.v -> 'id'))
         from unnest(array['iqc_record_lot', 'iqc_sampling_applied', 'iqc_indicator_result', 'iqc_condition_result', 'iqc_conclusion', 'record_confirmation']) t(t)),
      (select coalesce(jsonb_agg(c.v order by c.n), '[]') from jsonb_array_elements(p -> 'iqc_sample_result') with ordinality c(v, n)
         where c.v -> 'indicator_result_id' in (select y.v -> 'id' from jsonb_array_elements(p -> 'iqc_indicator_result') y(v) where y.v -> 'record_id' = r.v -> 'id')))::text)), '{}')
  from jsonb_array_elements(p -> 'iqc_record') r(v) $$;
create function qaf.finished(p_uid uuid) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(bool_and(status in ('APPROVED', 'SUPERSEDED', 'CANCELLED')), false) and not exists (select 1 from record_trash t where t.record_uid = p_uid) from iqc_record where record_uid = p_uid $$;

-- Cau truc cac bang: hai noi phai giong nhau moi phuc hoi duoc.
create function qaf.data_schema() returns text language sql stable set search_path to qaf, pg_temp as $$
  select md5(string_agg(t || ':' || a.attname || ':' || format_type(a.atttypid, a.atttypmod), ',' order by t collate "C", a.attname collate "C")) from unnest(core_tables() || rec_tables() || array['audit_log', 'security_log', 'record_counter', 'record_trash']) t
    join pg_attribute a on a.attrelid = ('qaf.' || quote_ident(t))::regclass and a.attnum > 0 and not a.attisdropped $$;

-- ---------------------------------------------------------------- Lap goi: begin -> rows (nhieu lan) -> refs / rest -> done
create function qaf.pack_need(p_kind text) returns integer language plpgsql stable set search_path to qaf, pg_temp as $$
begin
  if p_kind = 'BACKUP' then return need('core.backup_data'); end if;
  if p_kind is distinct from 'ARCHIVE' then perform refuse('Loại gói không hợp lệ.'); end if;
  perform need('iqc.view_iqcrecord'); return need('iqc.export_archive');
end $$;
create function qaf.pack_ticket(u integer, p jsonb) returns qaf.audit_log language plpgsql stable set search_path to qaf, pg_temp as $$
declare a audit_log;
begin
  select l.* into a from audit_log l join auth_user x on x.username = l.username and x.id = u where l.id = (p ->> 'ticket')::bigint and l.action = 'EXPORT' and l.entity = 'pack' and l.after ->> 'result' = 'STARTED' and l.after ->> 'kind' = p ->> 'kind' and l.at > clock_timestamp() - interval '6 hours';
  if a.id is null then perform refuse('Lần tạo gói này không còn hiệu lực. Hãy làm lại từ đầu.', 'EXPIRED'); end if;
  return a;
end $$;

-- Pham vi goi luu tru: theo ngay kiem tra cua Revision moi nhat (phieu huy chua co ngay kiem tra thi theo ngay nhan). out_: phieu trong pham vi nhung khong dua vao goi, kem ly do.
create function qaf.pack_scope(u integer, p jsonb, out uids uuid[], out words jsonb, out out_ jsonb, out v_use text) language plpgsql stable set search_path to qaf, pg_temp as $$
declare e text[] := '{}'; a record; b record; f bigint; f_name text; form_ text := strip(p ->> 'form'); st text := coalesce(strip(p ->> 'status'), 'ALL');
begin
  v_use := coalesce(strip(p ->> 'use'), data_use_now());
  if v_use <> all(ds_uses(u)) then e := e || 'Bạn không có quyền xem loại hồ sơ này.'::text; end if;
  words := jsonb_build_array(jsonb_build_array('Loại hồ sơ', use_name(v_use)));
  select * into a from parse_day(p ->> 'from'); select * into b from parse_day(p ->> 'to');
  if a.error is not null then e := e || ('Từ ngày: ' || a.error || '.'); end if;
  if b.error is not null then e := e || ('Đến ngày: ' || b.error || '.'); end if;
  if a.d > b.d then e := e || format('Khoảng ngày không đúng: %s – %s.', dmy(a.d), dmy(b.d)); end if;
  words := words || jsonb_build_array(jsonb_build_array('Ngày kiểm tra', case when num_nonnulls(a.d, b.d) = 0 then 'Tất cả' when b.d is null then 'từ ' || dmy(a.d) when a.d is null then 'đến ' || dmy(b.d) else dmy(a.d) || ' – ' || dmy(b.d) end));
  if strip(p ->> 'factory') is not null then
    if p ->> 'factory' ~ '^[0-9]{1,15}$' then select m.id, m.name into f, f_name from master_item m where m.id = (p ->> 'factory')::bigint and m.type_prefix = 'FAC'; end if;
    if f is null then e := e || 'Nhà máy không có trong danh mục.'::text; else words := words || jsonb_build_array(jsonb_build_array('Nhà máy', f_name)); end if;
  end if;
  if form_ is not null then if exists (select 1 from form where form_code = form_) then words := words || jsonb_build_array(jsonb_build_array('Biểu mẫu', form_)); else e := e || 'Biểu mẫu không có trong hệ thống.'::text; end if; end if;
  if st not in ('ALL', 'APPROVED', 'CANCELLED') then e := e || 'Trạng thái không hợp lệ.'::text; else words := words || jsonb_build_array(jsonb_build_array('Trạng thái', case st when 'ALL' then 'Đã phê duyệt và đã hủy' else status_name(st) end)); end if;
  perform refuse_all(e);
  with last_ as (select distinct on (r.record_uid) r.* from iqc_record r where r.data_use = v_use order by r.record_uid, r.revision_no desc),
  hit as (select r.record_uid, r.record_code, r.status, finished(r.record_uid) as done, exists (select 1 from record_trash t where t.record_uid = r.record_uid) as bin from last_ r
    where (a.d is null or coalesce(r.inspection_date, r.received_date) >= a.d) and (b.d is null or coalesce(r.inspection_date, r.received_date) <= b.d) and (f is null or r.factory_id = f)
      and (form_ is null or exists (select 1 from form_version v join form g on g.id = v.form_id where v.id = r.form_version_id and g.form_code = form_))
      -- Revision mo lai roi huy: phieu van con ban da phe duyet, nen van la phieu da phe duyet
      and (st = 'ALL' or (st = 'APPROVED') = exists (select 1 from iqc_record z where z.record_uid = r.record_uid and z.status in ('APPROVED', 'SUPERSEDED')) or not finished(r.record_uid)))
  select coalesce(array_agg(record_uid order by record_code collate "C") filter (where done), '{}'), coalesce(jsonb_agg(jsonb_build_array(record_code, case when bin then 'Đang ở Thùng rác' else 'Còn bản đang làm (' || status_name(status) || ')' end) order by record_code collate "C") filter (where not done), '[]') into uids, out_ from hit;
end $$;

-- p {kind, pack_id, preview, since} + bo loc cua goi luu tru.
create function public.qaf_pack_begin(p jsonb) returns jsonb language plpgsql volatile security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare k text := p ->> 'kind'; u integer := pack_need(k); s record; o jsonb; ids uuid[]; v_since timestamptz; v_at timestamptz := clock_timestamp(); t bigint;
begin
  if exists (select 1 from load_state where state = 'OPEN') then perform refuse('Database này đang được phục hồi dở. Hãy hoàn tất phục hồi trước.', 'DB_READ_ONLY'); end if;
  if k = 'ARCHIVE' and jsonb_typeof(p -> 'merge') = 'array' then                          -- gop cac goi da co, khong doc phieu nao
    ids := '{}'; o := jsonb_build_object('words', jsonb_build_array(jsonb_build_array('Gộp từ', format('%s gói: %s', jsonb_array_length(p -> 'merge'), (select string_agg(left(x, 36), ', ') from jsonb_array_elements_text(p -> 'merge') x)))), 'left', '[]'::jsonb);
  elsif k = 'ARCHIVE' then select * into s from pack_scope(u, p); ids := s.uids; o := jsonb_build_object('words', s.words, 'left', s.out_, 'use', s.v_use);
  else
    v_since := (p ->> 'since')::timestamptz - interval '1 hour';                       -- doc chong mot gio: giao dich dang do luc sao luu truoc khong bi sot
    -- Phieu nap lai tu goi luu tru giu ngay sua cu, nen xet ca nhat ky.
    ids := array(select r.record_uid from iqc_record r group by r.record_uid, r.record_code having v_since is null or max(r.updated_at) >= v_since or r.record_code in (select split_part(l.entity_id, ' ', 1) from audit_log l where l.entity = 'iqc_record' and l.at >= v_since) order by r.record_code collate "C");
    o := jsonb_build_object('words', jsonb_build_array(jsonb_build_array('Phạm vi', case when v_since is null then 'Toàn bộ' else 'Phần thay đổi' end)), 'left', '[]'::jsonb, 'all', (select coalesce(jsonb_agg(distinct record_uid), '[]') from iqc_record),
      'logs', (select jsonb_object_agg(z.t, jsonb_build_array(z.n, z.m)) from (select 'audit_log' as t, count(*) as n, coalesce(max(id), 0) as m from audit_log union all select 'security_log', count(*), coalesce(max(id), 0) from security_log) z));
  end if;
  o := o || jsonb_build_object('db', (select db_code from db_setting), 'environment', (select environment from qaf_environment), 'stage', (select stage from qaf_environment), 'instance', (select instance_id from qaf_environment), 'schema', data_schema(), 'core_no', sync_view(false) -> 'no', 'at', v_at,
    'records', (select coalesce(jsonb_agg(jsonb_build_array(q.record_uid, q.code, q.n) order by q.code collate "C"), '[]') from (select r.record_uid, min(r.record_code) as code, count(*) as n from iqc_record r where r.record_uid = any(ids) group by 1) q),
    'chars', (select coalesce(round(avg(length(rec_raw(x.uid, true)::text)) * cardinality(ids)), 0) from (select z.uid from unnest(ids) with ordinality z(uid, n) order by md5(z.uid::text) limit 10) x));
  if coalesce((p ->> 'preview')::boolean, false) then return o; end if;
  if coalesce(p ->> 'pack_id', '') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then perform refuse('Mã gói không hợp lệ.'); end if;
  insert into audit_log (at, username, action, entity, entity_id, after) select v_at, x.username, 'EXPORT', 'pack', p ->> 'pack_id', jsonb_build_object('kind', k, 'result', 'STARTED', 'scope', o -> 'words', 'records', cardinality(ids)) from auth_user x where x.id = u returning id into t;
  return o || jsonb_build_object('ticket', t);
end $$;

-- Goc cua phan danh muc ma phieu dung toi; qaf_pack_refs mo rong ra du.
create function qaf.rec_refs(p_uid uuid) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  with r as materialized (select * from iqc_record where record_uid = p_uid), a as materialized (select x.* from iqc_sampling_applied x where x.record_id in (select id from r))
  select jsonb_build_object(
    'form_version', (select coalesce(jsonb_agg(distinct form_version_id), '[]') from r), 'standard_set_version', (select coalesce(jsonb_agg(distinct v), '[]') from (select standard_set_version_id from r union select l.version_id from a join standard_line l on l.id = a.standard_line_id) z(v) where v is not null),
    'sampling_standard_version', (select coalesce(jsonb_agg(distinct ss_version_id), '[]') from a where ss_version_id is not null),
    'master_item', (select coalesce(jsonb_agg(distinct v), '[]') from (select unnest(array[factory_id, package_id, supplier_org_id, manufacturer_org_id, lid_manufacturer_org_id, lid_supplier_org_id, qty_uom_id]) from r union select sample_uom_id from a union select x.qty_uom_id from iqc_record_lot x where x.record_id in (select id from r)
        union select x.indicator_id from iqc_indicator_result x where x.record_id in (select id from r) union select m.id from r cross join lateral jsonb_each_text(record_values(r.extra)) e join master_item m on m.master_code = e.value) z(v) where v is not null),
    'auth_user', (select coalesce(jsonb_agg(distinct v), '[]') from (select created_by from r union select updated_by from r union select x.user_id from record_confirmation x where x.record_id in (select id from r) union select x.by_user from record_status_history x where x.record_id in (select id from r)
        union select unnest(array[x.chosen_by, x.confirmed_by]) from iqc_conclusion x where x.record_id in (select id from r) union select x.user_id from iqc_draft_change x where x.record_id in (select id from r)) z(v) where v is not null)) $$;

-- Nhung gi trinh doc ngoai tuyen can de hien mot Revision, dung nhu trang Web hien, bo phan chi co nghia voi nguoi dang nhap.
create function qaf.rec_view(u integer, r qaf.iqc_record, p_current boolean) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', r.id, 'rev', r.revision_no, 'current', p_current, 'row', list_row(r), 'factory', r.factory_id, 'final', (select c.final from iqc_conclusion c where c.record_id = r.id),
    'page', g.v || jsonb_build_object('flags', (select jsonb_object_agg(k, false) from jsonb_object_keys(g.v -> 'flags') k), 'why', '', 'stop', '[]'::jsonb, 'same_lot', null, 'std_notice', null, 'std_misfit', null),
    'history', public.qaf_record_history(r.id), 'file', record_file(r.id, 'pdf'), 'data', ds_record(r, p_current),
    'n', (select jsonb_build_object('RECORD', 1, 'LOT', n.n_lot, 'FIELD', n.n_field, 'REPEAT_FIELD', 0, 'INDICATOR', n.n_ind, 'CONDITION', n.n_cond, 'SAMPLE', n.n_sample, 'WORKFLOW', n.n_flow) from ds_count(array[r.id]) n))
  from (select record_page(u, r.id, false)) g(v) $$;

-- p {kind, ticket, uids}. Moi phieu la mot khoi tron ven tai mot thoi diem.
create function public.qaf_pack_rows(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare k text := p ->> 'kind'; u integer := pack_need(k); a audit_log := pack_ticket(u, p); ids uuid[] := array(select x::uuid from jsonb_array_elements_text(p -> 'uids') x); o jsonb := '[]'; skip jsonb := '[]'; x uuid; raw jsonb; cur bigint[];
begin
  if cardinality(ids) not between 1 and 50 then perform refuse('Mỗi lần đọc từ 1 đến 50 phiếu.'); end if;
  foreach x in array ids loop
    if k = 'ARCHIVE' and (not finished(x) or exists (select 1 from iqc_record r where r.record_uid = x and r.data_use <> all(ds_uses(u)))) then skip := skip || to_jsonb(x); continue; end if;
    raw := rec_raw(x, k = 'ARCHIVE');
    if raw -> 'iqc_record' = '[]' then skip := skip || to_jsonb(x); continue; end if;
    cur := ds_current(array(select r.id from iqc_record r where r.record_uid = x));
    o := o || jsonb_build_array(jsonb_build_object('uid', x, 'code', raw -> 'iqc_record' -> 0 -> 'record_code', 'raw', raw::text, 'sha', sha(raw::text))
      || case when k = 'ARCHIVE' then jsonb_build_object('marks', rec_marks(raw), 'refs', rec_refs(x), 'revs', (select jsonb_agg(rec_view(u, r, r.id = any(cur)) order by r.revision_no) from iqc_record r where r.record_uid = x)) else '{}' end);
  end loop;
  return jsonb_build_object('core_no', sync_view(false) -> 'no', 'bundles', o, 'skipped', skip);
end $$;

-- Danh muc, bieu mau, tieu chuan, bang lay mau ma cac phieu trong goi dung toi. Tai khoan: chi ten, khong co gi de dang nhap. Tra ve {bang: [[khoa, dong], ...]}.
create function public.qaf_pack_refs(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set timezone to 'UTC' set statement_timeout to '60s' as $$
declare u integer := pack_need('ARCHIVE'); q jsonb := p -> 'refs'; fv bigint[]; sv bigint[]; pv bigint[]; m bigint[]; us bigint[]; fl bigint[]; o jsonb := '{}'; k record; r jsonb;
begin
  perform pack_ticket(u, p);
  fv := array(select x::bigint from jsonb_array_elements_text(q -> 'form_version') x); sv := array(select x::bigint from jsonb_array_elements_text(q -> 'standard_set_version') x);
  us := array(select x::bigint from jsonb_array_elements_text(q -> 'auth_user') x);
  pv := array(select x::bigint from jsonb_array_elements_text(q -> 'sampling_standard_version') x union select l.sampling_standard_version_id from standard_line l where l.version_id = any(sv) and l.sampling_standard_version_id is not null);
  fl := array(select distinct (i.v ->> 'fv')::bigint from form_version f cross join lateral jsonb_array_elements(coalesce(f.layout -> 'groups', '[]')) g(v) cross join lateral jsonb_array_elements(coalesce(g.v -> 'items', '[]')) i(v) where f.id = any(fv) and i.v ->> 'fv' ~ '^[0-9]+$');
  m := array(select x::bigint from jsonb_array_elements_text(q -> 'master_item') x
    union select z.v from standard_line l cross join lateral (values (l.indicator_id), (l.uom_id), (l.sample_uom_id), (l.sample_amount_uom_id)) z(v) where l.version_id = any(sv) and z.v is not null
    union select z.v from standard_scope s cross join lateral (values (s.object_id), (s.supplier_org_id), (s.manufacturer_org_id), (s.factory_id)) z(v) where s.version_id = any(sv) and z.v is not null
    union select w.uom_id from field_version w where w.id = any(fl) and w.uom_id is not null
    union select i.id from form_version f cross join lateral jsonb_array_elements(coalesce(f.layout -> 'conditions', '[]')) c(v) join master_item i on i.master_code = c.v ->> 'par' where f.id = any(fv));
  m := array(select unnest(m) union select g.group_id from master_item g where g.id = any(m) and g.group_id is not null);
  for k in select * from (values
      ('form_version', 'id = any($1)'), ('form', 'id in (select form_id from form_version where id = any($1))'), ('field_version', 'id = any($6)'), ('field_library', 'id in (select field_id from field_version where id = any($6))'),
      ('standard_set_version', 'id = any($2)'), ('standard_set', 'id in (select standard_set_id from standard_set_version where id = any($2))'), ('standard_line', 'version_id = any($2)'), ('standard_scope', 'version_id = any($2)'),
      ('sampling_standard_version', 'id = any($3)'), ('sampling_standard', 'id in (select sampling_standard_id from sampling_standard_version where id = any($3))'), ('sampling_code_letter', 'ss_version_id = any($3)'), ('sampling_aql_cell', 'code_letter_id in (select id from sampling_code_letter where ss_version_id = any($3))'),
      ('sampling_plan_entry', 'ss_version_id = any($3)'), ('sampling_source_mark', 'ss_version_id = any($3)'), ('master_item', 'id = any($4)'), ('master_schema_version', 'id in (select schema_version_id from master_item where id = any($4))'), ('master_type', 'prefix in (select type_prefix from master_item where id = any($4))'),
      ('auth_user', 'id = any($5)'), ('user_profile', 'user_id = any($5)')) z(tab, cond) loop
    execute format('select coalesce(jsonb_agg(jsonb_build_array((select string_agg(to_jsonb(x) ->> c, ''/'' order by c) from unnest(core_key(%L)) c), (%s)::text)), ''[]'') from (select * from %I where %s) x', k.tab,
      case k.tab when 'auth_user' then 'jsonb_build_object(''id'', x.id, ''username'', x.username)' when 'user_profile' then 'jsonb_build_object(''user_id'', x.user_id, ''uid'', x.uid, ''display_name'', x.display_name, ''job_title'', x.job_title)' else 'to_jsonb(x)' end, k.tab, k.cond) into r using fv, sv, pv, m, us, fl;
    o := o || jsonb_build_object(k.tab, r);
  end loop;
  return o;
end $$;

-- Phan con lai cua backup. p {ticket, part, after, since}. Khong co khoa ghep doi, khong co mat khau.
create function public.qaf_pack_rest(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set timezone to 'UTC' set statement_timeout to '60s' as $$
declare u integer := pack_need('BACKUP'); a audit_log := pack_ticket(u, p || '{"kind": "BACKUP"}'); k text := p ->> 'part'; o jsonb := '{}'; t text; r text; v_since timestamptz := (p ->> 'since')::timestamptz - interval '1 hour'; v_after bigint := coalesce((p ->> 'after')::bigint, 0);
begin
  if k in ('audit_log', 'security_log') then
    execute format('select jsonb_build_object(''n'', count(*), ''last'', max(x.id), ''raw'', coalesce(jsonb_agg(to_jsonb(x) order by x.id), ''[]'')::text) from (select * from %I z where z.id > $1 and ($2::timestamptz is null or z.at >= $2 or %s) order by z.id limit 2000) x', k, case k when 'audit_log' then 'z.entity = ''iqc_record'' and split_part(z.entity_id, '' '', 1) in (select split_part(l.entity_id, '' '', 1) from audit_log l where l.action = ''IMPORT'' and l.at >= $2)' else 'false' end) into o using v_after, v_since;
    return o || jsonb_build_object('sha', sha(o ->> 'raw'));
  elsif k = 'small' then
    foreach t in array array['record_counter', 'record_trash'] || case when (select db_code from db_setting) = 'DB01' then array['pack_key', 'pack_log'] else '{}' end loop
      execute format('select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text collate "C"), ''[]'')::text from %I x', t) into r; o := o || jsonb_build_object(t, r);
    end loop;
    return jsonb_build_object('tabs', o, 'sha', sha(o::text));
  elsif k = 'core' then
    perform need_core();
    foreach t in array core_tables() loop execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'')::text from %I x', t) into r; o := o || jsonb_build_object(t, r); end loop;
    return jsonb_build_object('tabs', o, 'sha', sha(o::text), 'digest', core_digest(), 'no', (select no from core_head));
  end if;
  perform refuse('Phần sao lưu không hợp lệ.'); return null;
end $$;

-- ---------------------------------------------------------------- So goi va khoa (DB01)
create function qaf.pack_reader() returns integer language plpgsql stable set search_path to qaf, pg_temp as $$
declare u integer := uid();
begin
  if not (has_perm(u, 'core.backup_data') or has_perm(u, 'iqc.export_archive') or has_perm(u, 'iqc.import_archive')) then perform refuse('Bạn không có quyền thực hiện việc này.', 'NOT_ALLOWED'); end if;
  return u;
end $$;
create function public.qaf_pack_state() returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := pack_reader(); b boolean := has_perm(u, 'core.backup_data');
begin
  return jsonb_build_object('db', (select db_code from db_setting), 'environment', (select environment from qaf_environment), 'instance', (select instance_id from qaf_environment), 'uses', (select coalesce(jsonb_agg(jsonb_build_array(x, use_name(x))), '[]') from unnest(ds_uses(u)) x), 'loading', (select jsonb_build_object('pack_id', pack_id, 'by', started_by, 'at', started_at) from load_state where state = 'OPEN'),
    'keys', (select coalesce(jsonb_agg(jsonb_build_object('key_id', k.key_id, 'use', k.use, 'public', k.public_key, 'by', username(k.created_by), 'at', k.created_at, 'retired', k.retired_at) order by k.created_at desc), '[]') from pack_key k where b or k.use = 'ARCHIVE'),
    'log', (select coalesce(jsonb_agg(to_jsonb(l) order by l.made_at desc), '[]') from (select * from pack_log z where b or z.kind = 'ARCHIVE' order by z.made_at desc limit 200) l));
end $$;
create function public.qaf_pack_key(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.backup_data'); k jsonb := p -> 'public'; v text := p ->> 'use'; i text := p ->> 'key_id';
begin
  perform need_core();
  -- Chi nhan phan cong khai cua khoa RSA 3072 tro len. Phan bi mat (d, p, q...) co mat la tu choi.
  if coalesce(v, '') not in ('BACKUP', 'ARCHIVE') or jsonb_typeof(k) is distinct from 'object' or (select array_agg(x order by x) from jsonb_object_keys(k) x) <> array['e', 'kty', 'n'] or k ->> 'kty' <> 'RSA' or length(k ->> 'n') not between 512 and 1024 or k ->> 'n' !~ '^[A-Za-z0-9_-]+$' or k ->> 'e' !~ '^[A-Za-z0-9_-]{1,8}$' then
    perform refuse('Khóa công khai không hợp lệ.');
  end if;
  if i is distinct from left(sha(k ->> 'n'), 16) then perform refuse('Mã khóa không đúng với nội dung khóa.'); end if;
  if exists (select 1 from pack_key where key_id = i) then perform refuse('Khóa này đã có.', 'STALE'); end if;
  update pack_key set retired_at = clock_timestamp() where use = v and retired_at is null;
  insert into pack_key (key_id, use, public_key, created_by) values (i, v, k, u);
  perform audit(u, 'CREATE', 'pack_key', i, null, jsonb_build_object('use', v));
  return public.qaf_pack_state();
end $$;
create function public.qaf_pack_done(p jsonb) returns boolean language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := pack_need(p ->> 'kind'); a audit_log := pack_ticket(u, p); v_home boolean := exists (select 1 from db_setting where db_code = 'DB01');
begin
  if exists (select 1 from audit_log l where l.entity = 'pack' and l.entity_id = a.entity_id and l.after -> 'ticket' = to_jsonb(a.id)) then return false; end if;
  if v_home then
    if not exists (select 1 from pack_key where key_id = p ->> 'key_id' and use = p ->> 'kind' and retired_at is null) then perform refuse('Khóa của gói không phải khóa đang dùng. Hãy tải lại trang rồi tạo gói lại.', 'STALE'); end if;
    insert into pack_log (pack_id, kind, key_id, made_by, base, starts, scope, counts, bytes, sha256, seconds) values (a.entity_id::uuid, p ->> 'kind', p ->> 'key_id', a.username, (p ->> 'base')::uuid, coalesce(p -> 'starts', '{}'), coalesce(p -> 'scope', '[]'), coalesce(p -> 'counts', '{}'), (p ->> 'bytes')::bigint, p ->> 'sha256', (p ->> 'seconds')::numeric);
  end if;
  perform audit(u, 'EXPORT', 'pack', a.entity_id, null, jsonb_build_object('ticket', a.id, 'kind', p ->> 'kind', 'result', 'MADE', 'sha256', p ->> 'sha256', 'bytes', p -> 'bytes', 'key_id', p ->> 'key_id'));
  return true;
end $$;
-- Nguoi dung chon lai tep tu noi cat giu; trang Web tinh dau van tay cua ca tep roi hoi o day.
create function public.qaf_pack_check(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := pack_reader(); l pack_log;
begin
  update pack_log z set checked_by = coalesce(z.checked_by, username(u)), checked_at = coalesce(z.checked_at, clock_timestamp()) where z.sha256 = p ->> 'sha256' and (z.kind = 'ARCHIVE' or has_perm(u, 'core.backup_data')) returning * into l;
  if l.pack_id is null then perform refuse('Tệp này không có trong sổ gói của hệ thống: tệp đã bị sửa, bị hỏng khi tải, hoặc được lập ở nơi khác.', 'NOT_FOUND'); end if;
  perform audit(u, 'CHECK', 'pack', l.pack_id::text, null, jsonb_build_object('sha256', l.sha256));
  return to_jsonb(l);
end $$;

-- ---------------------------------------------------------------- Dat dong nguyen ban vao bang
-- Tat cac chot chan dang bat cua mot so bang trong giao dich nay, tra ve danh sach de bat lai dung nhung cai do.
create function qaf.quiet(p_tabs text[]) returns text[] language plpgsql set search_path to qaf, pg_temp as $$
declare k record; o text[] := '{}';
begin
  set constraints all immediate;
  for k in select c.relname::text as tab, t.tgname::text as trg from pg_trigger t join pg_class c on c.oid = t.tgrelid where c.relnamespace = 'qaf'::regnamespace and c.relname = any(p_tabs) and not t.tgisinternal and t.tgenabled <> 'D' loop
    execute format('alter table qaf.%I disable trigger %I', k.tab, k.trg); o := o || (k.tab || '.' || k.trg);
  end loop;
  set constraints all deferred;
  return o;
end $$;
create function qaf.loud(p text[]) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare x text;
begin
  set constraints all immediate;
  foreach x in array p loop execute format('alter table qaf.%I enable trigger %I', split_part(x, '.', 1), split_part(x, '.', 2)); end loop;
end $$;
create function qaf.raw_put(p_tab text, p_rows jsonb) returns integer language plpgsql set search_path to qaf, pg_temp set timezone to 'UTC' as $$
declare l text := (select string_agg(quote_ident(x), ', ' order by n) from unnest(core_columns(p_tab)) with ordinality q(x, n)); n integer;
begin
  execute format('insert into qaf.%I (%s) overriding system value select %s from jsonb_populate_recordset(null::qaf.%I, $1)', p_tab, l, l, p_tab) using p_rows;
  get diagnostics n = row_count; return n;
end $$;
-- Dat mot phieu; dat xong doc lai phai co du moi dong va moi gia tri da dua vao.
create function qaf.rec_put(p_uid uuid, p_raw jsonb) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare t text; back jsonb; tabs text[] := rec_tables() || case when p_raw ? 'audit_log' then array['audit_log'] else '{}' end;
begin
  if (select array_agg(x order by x) from jsonb_object_keys(p_raw) x) <> (select array_agg(x order by x) from unnest(tabs) x) or jsonb_array_length(p_raw -> 'iqc_record') = 0 or exists (select 1 from jsonb_array_elements(p_raw -> 'iqc_record') x where x ->> 'record_uid' is distinct from p_uid::text) then
    perform refuse('Nội dung phiếu trong gói không đúng cấu trúc.');
  end if;
  foreach t in array tabs loop
    if t = 'audit_log' then perform raw_put(t, coalesce((select jsonb_agg(x) from jsonb_array_elements(p_raw -> t) x where not exists (select 1 from audit_log l where l.id = (x ->> 'id')::bigint)), '[]'));
    else perform raw_put(t, p_raw -> t); end if;
  end loop;
  back := rec_raw(p_uid, p_raw ? 'audit_log');
  foreach t in array tabs loop
    if jsonb_array_length(back -> t) <> jsonb_array_length(p_raw -> t) or not (back -> t) @> (p_raw -> t) then perform refuse(format('Phiếu %s đọc lại không giống trong gói (%s). Không ghi gì.', p_raw -> 'iqc_record' -> 0 ->> 'record_code', t)); end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- Nap lai ho so tu goi luu tru
-- p {environment, source, check, bundles: [{uid, raw}]}. Phieu da co va giong: giu nguyen. Da co ma khac: khong dung toi, bao ra. Chua co: them vao, giu ma va UUID cu.
create function public.qaf_import(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := need('iqc.import_archive'); s db_setting; b record; raw jsonb; x uuid; have jsonb; got jsonb; st text; o jsonb := '[]'; off_ text[]; code_ text; dry boolean := coalesce((p ->> 'check')::boolean, true);
begin
  select * into s from db_setting;
  if p ->> 'environment' is distinct from (select environment from qaf_environment) then perform refuse('Gói thuộc môi trường khác (FAKE và REAL không được trộn).', 'NOT_ALLOWED'); end if;
  if not exists (select 1 from qaf_environment where instance_id::text = p ->> 'source') and not exists (select 1 from load_state where source::text = p ->> 'source') then perform refuse('Gói được lập từ một hệ thống khác nên không nạp vào đây được. Vẫn đọc được bằng trình đọc ngoại tuyến.', 'NOT_ALLOWED'); end if;
  if jsonb_typeof(p -> 'bundles') is distinct from 'array' or jsonb_array_length(p -> 'bundles') not between 1 and 50 then perform refuse('Mỗi lần nạp từ 1 đến 50 phiếu.'); end if;
  if not dry and (s.mode = 'READ_ONLY' or used_mb() * 100 / s.limit_mb >= 85) then perform refuse('Database này đang chỉ đọc hoặc đã đầy tới mức 85% nên không nạp thêm.', 'DB_READ_ONLY'); end if;
  if not dry then off_ := quiet(rec_tables() || array['audit_log']); end if;
  for b in select v ->> 'uid' as uid, (v ->> 'raw')::jsonb as raw from jsonb_array_elements(p -> 'bundles') v loop
    x := b.uid::uuid; raw := b.raw; code_ := raw -> 'iqc_record' -> 0 ->> 'record_code';
    if exists (select 1 from iqc_record where record_uid = x) then
      have := rec_marks(rec_raw(x, false)); got := rec_marks(raw); st := case when have @> got then 'SAME' when got @> have then 'NEWER' else 'DIFFERENT' end;
    elsif code_ is null or right(code_, 6)::integer not between s.no_from and s.no_to then st := 'OTHER_DB';
    elsif exists (select 1 from iqc_record where record_code = code_) then st := 'CODE_TAKEN';
    elsif exists (select 1 from jsonb_array_elements(raw -> 'iqc_record') z where coalesce(z ->> 'status', '') not in ('APPROVED', 'SUPERSEDED', 'CANCELLED') or z ->> 'data_use' is distinct from data_use_now() and not (data_use_now() = 'OFFICIAL' and z ->> 'data_use' = 'UAT')) then st := 'NOT_FINISHED';
    elsif dry then st := 'NEW';
    else
      perform rec_put(x, raw); st := 'ADDED';
      perform audit(u, 'IMPORT', 'iqc_record', record_label(code_, (select max(revision_no) from iqc_record where record_uid = x)), null, jsonb_build_object('reason', 'Nạp lại từ gói lưu trữ ' || left(coalesce(p ->> 'pack_id', ''), 36)));
    end if;
    o := o || jsonb_build_array(jsonb_build_array(x, code_, st));
  end loop;
  if not dry then
    begin perform loud(off_); exception when foreign_key_violation then perform refuse('Phiếu trong gói dùng danh mục không có ở đây. Không nạp phiếu nào trong lượt này.'); end;
  end if;
  return o;
end $$;

-- ---------------------------------------------------------------- Phuc hoi ca Database tu ban sao luu, chi vao Database con trong
-- p {step, pack_id, db, environment, schema, source, core_no, ...}. Lam lai mot buoc da xong thi khong them gi.
create function public.qaf_load(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := need('core.backup_data'); k text := p ->> 'step'; s db_setting; l load_state; e text[] := '{}'; t text; off_ text[]; b record; n bigint; m bigint; raw jsonb; me text; my_auth uuid; tabs text[]; z record;
begin
  if not is_boss(u) then perform refuse('Chỉ tài khoản Quản trị hệ thống mới phục hồi được.', 'NOT_ALLOWED'); end if;
  select * into s from db_setting; select * into l from load_state where state = 'OPEN';
  if k in ('check', 'open') then
    if p ->> 'db' is distinct from s.db_code then e := e || format('Bản sao lưu là của %s, Database này là %s.', p ->> 'db', s.db_code); end if;
    if p ->> 'environment' is distinct from (select environment from qaf_environment) then e := e || 'Bản sao lưu thuộc môi trường khác (FAKE và REAL không được trộn).'::text; end if;
    if p ->> 'schema' is distinct from data_schema() then e := e || 'Bản sao lưu thuộc phiên bản cấu trúc khác. Hãy cài đúng phiên bản phần mềm của lúc sao lưu trước.'::text; end if;
    if l.pack_id is not null and l.pack_id::text is distinct from p ->> 'pack_id' then e := e || format('Đang phục hồi dở từ bản sao lưu khác (%s).', l.pack_id); end if;
    if l.pack_id is null and (exists (select 1 from iqc_record) or s.db_code = 'DB01' and exists (select 1 from master_item)) then e := e || format('%s đang có dữ liệu. Chỉ phục hồi được vào Database còn trống, để không ghi đè dữ liệu đang dùng.', s.db_code); end if;
    if s.db_code = 'DB02' and not (core_ready() and coalesce((select applied from sync_state), 0) >= coalesce((p ->> 'core_no')::bigint, 0)) then e := e || 'DB02 chưa có đủ danh mục. Hãy phục hồi DB01 và ghép đôi hai Database trước.'::text; end if;
    if k = 'check' then return jsonb_build_object('problems', to_jsonb(e), 'again', l.pack_id is not null); end if;
    perform refuse_all(e);
    if l.pack_id is null then
      insert into load_state (pack_id, source, state, started_by) values ((p ->> 'pack_id')::uuid, (p ->> 'source')::uuid, 'OPEN', username(u));
      update db_setting set mode = 'READ_ONLY' where only_row;
      -- Nhat ky cua Database moi (vai dong tu luc lap) nhuong so thu tu cho nhat ky trong ban sao luu; noi dung giu nguyen.
      foreach t in array array['audit_log', 'security_log'] loop
        off_ := quiet(array[t]);
        n := greatest(coalesce((p -> 'last' ->> t)::bigint, 0), s.id_from) + 1000;
        execute format('update qaf.%I set id = id - $1 + $2 where id >= $1', t) using s.id_from, n;
        execute format('select coalesce(max(id), $1) + 1 from qaf.%I', t) into m using n;
        perform loud(off_);
        execute format('alter table qaf.%I alter column id restart with %s', t, m);
      end loop;
      perform audit(u, 'LOAD_START', 'pack', p ->> 'pack_id', null, jsonb_build_object('source', p ->> 'source'));
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if k = 'close' and exists (select 1 from load_state where pack_id::text = p ->> 'pack_id' and state = 'DONE') then return jsonb_build_object('ok', true, 'again', true); end if;
  if l.pack_id is null or l.pack_id::text is distinct from p ->> 'pack_id' then perform refuse('Chưa mở lần phục hồi này.', 'STALE'); end if;

  if k = 'core' then
    perform need_core_home();
    if exists (select 1 from master_item) then return jsonb_build_object('ok', true, 'again', true); end if;
    me := lower(username(u)); my_auth := (select auth_uid from auth_user where id = u);
    tabs := core_tables(); off_ := quiet(tabs || array['pack_key']); delete from pack_key where true;
    foreach t in array tabs loop execute format('delete from qaf.%I where true', t); end loop;
    foreach t in array tabs loop perform raw_put(t, (p -> 'tabs' ->> t)::jsonb); end loop;
    if core_digest() <> p -> 'digest' then perform refuse('Danh mục đọc lại không giống trong bản sao lưu. Không ghi gì.'); end if;
    -- Dang nhap: mat khau khong nam trong ban sao luu. Noi lai theo ten voi nguoi dung dang co o phan dang nhap cua project nay.
    update auth_user set auth_uid = null where auth_uid is not null;
    update auth_user a set auth_uid = x.id from auth.users x where lower(x.email) = lower(a.username) || '@' || s.login_domain;
    update auth_user a set auth_uid = null where a.auth_uid = my_auth and lower(a.username) <> me;
    update auth_user a set auth_uid = my_auth where lower(a.username) = me;
    n := (select id from auth_user where lower(username) = me);
    if n is null or not is_boss(n::integer) or not has_perm(n::integer, 'core.backup_data') then perform refuse('Tài khoản đang dùng không phải là quản trị có quyền sao lưu trong bản sao lưu này. Hãy đăng nhập bằng đúng tên tài khoản quản trị của hệ thống cũ.', 'NOT_ALLOWED'); end if;
    update core_head set no = (p ->> 'no')::bigint where only_row;
    perform loud(off_);
    for z in select c.table_name::text as t, c.column_name::text as c from information_schema.columns c where c.table_schema = 'qaf' and c.is_identity = 'YES' and c.table_name = any(tabs) loop
      execute format('select coalesce(max(%I), 0) + 1 from qaf.%I', z.c, z.t) into m; execute format('alter table qaf.%I alter column %I restart with %s', z.t, z.c, m);
    end loop;
  elsif k = 'records' then
    off_ := quiet(rec_tables());
    for b in select (v ->> 'uid')::uuid as uid, v ->> 'raw' as raw, v ->> 'sha' as sha from jsonb_array_elements(p -> 'bundles') v loop
      if sha(b.raw) is distinct from b.sha then perform refuse('Nội dung phiếu bị sai lệch khi truyền. Hãy làm lại.'); end if;
      if exists (select 1 from iqc_record where record_uid = b.uid) then continue; end if;
      raw := b.raw::jsonb; perform rec_put(b.uid, raw);
    end loop;
    perform loud(off_);
  elsif k = 'logs' then
    t := p ->> 'tab'; if t not in ('audit_log', 'security_log') then perform refuse('Phần phục hồi không hợp lệ.'); end if;
    if sha(p ->> 'raw') is distinct from p ->> 'sha' then perform refuse('Nhật ký bị sai lệch khi truyền. Hãy làm lại.'); end if;
    raw := (p ->> 'raw')::jsonb; off_ := quiet(array[t]);
    execute format('select coalesce(jsonb_agg(v), ''[]'') from jsonb_array_elements($1) v where not exists (select 1 from qaf.%I x where x.id = (v ->> ''id'')::bigint)', t) into raw using raw;
    perform raw_put(t, raw); perform loud(off_);
  elsif k = 'small' then
    if sha((p -> 'tabs')::text) is distinct from p ->> 'sha' then perform refuse('Nội dung bị sai lệch khi truyền. Hãy làm lại.'); end if;
    tabs := array['record_counter', 'record_trash'] || case s.db_code when 'DB01' then array['pack_key', 'pack_log'] else '{}' end; off_ := quiet(tabs);
    foreach t in array tabs loop execute format('delete from qaf.%I where true', t); perform raw_put(t, (p -> 'tabs' ->> t)::jsonb); end loop;
    perform loud(off_);
  elsif k = 'close' then
    for z in select x.key as t, x.value::bigint as n from jsonb_each_text(p -> 'counts') x where x.key = any(rec_tables() || array['record_trash', 'record_counter']) loop
      execute format('select count(*) from qaf.%I', z.t) into n;
      if n <> z.n then e := e || format('%s: có %s dòng, bản sao lưu có %s.', z.t, n, z.n); end if;
    end loop;
    foreach t in array array['audit_log', 'security_log'] loop                                  -- nhat ky cua Database moi nam sau cac so nay
      execute format('select count(*) from qaf.%I where id <= $1', t) into n using (p -> 'last' ->> t)::bigint;
      if n is distinct from (p -> 'counts' ->> t)::bigint then e := e || format('%s: có %s dòng, bản sao lưu có %s.', t, n, p -> 'counts' ->> t); end if;
    end loop;
    if not p -> 'counts' ?& array['iqc_record', 'iqc_sample_result', 'record_confirmation', 'record_status_history'] then e := e || 'Thiếu số đếm để kiểm tra.'::text; end if;
    perform refuse_all(e);
    for z in select c.table_name::text as t from information_schema.columns c where c.table_schema = 'qaf' and c.is_identity = 'YES' and c.column_name = 'id' and c.table_name = any(rec_tables()) loop
      execute format('select greatest(coalesce(max(id), 0) + 1, $1) from qaf.%I', z.t) into m using s.id_from; execute format('alter table qaf.%I alter column id restart with %s', z.t, m);
    end loop;
    update db_setting set mode = 'OPEN' where only_row;
    update load_state set state = 'DONE', done_at = clock_timestamp() where pack_id = l.pack_id;
    perform audit(u, 'LOAD_DONE', 'pack', p ->> 'pack_id', null, p -> 'counts');
  else perform refuse('Phần phục hồi không hợp lệ.');
  end if;
  return jsonb_build_object('ok', true);
end $$;
create function qaf.need_core_home() returns void language plpgsql stable set search_path to qaf, pg_temp as $$
begin if not exists (select 1 from db_setting where db_code = 'DB01') then perform refuse('Dữ liệu dùng chung chỉ phục hồi tại Database chính.', 'CORE_READ_ONLY'); end if; end $$;

revoke all on qaf.pack_key, qaf.pack_log, qaf.load_state from public, anon, authenticated;
revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_record_export(bigint, text)', 'qaf_pack_begin(jsonb)', 'qaf_pack_rows(jsonb)', 'qaf_pack_refs(jsonb)', 'qaf_pack_rest(jsonb)', 'qaf_pack_state()', 'qaf_pack_key(jsonb)', 'qaf_pack_done(jsonb)', 'qaf_pack_check(jsonb)', 'qaf_import(jsonb)', 'qaf_load(jsonb)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon;';
    execute 'grant execute on function public.' || f || ' to authenticated;';
  end loop;
end $$;
