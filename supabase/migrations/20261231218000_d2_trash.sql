-- D3-09a: tai khoan quan tri tu cap duoc moi quyen (DEC-347) va quyen xoa du lieu (DEC-348).
-- Xoa la dua vao Thung rac: dong du lieu van con, chi co them mot dau. Moi noi tim, chon, dem, xuat deu bo qua muc co dau; go dau la khoi phuc.
-- Dau cua danh muc, tieu chuan, ke hoach lay mau, bieu mau, truong o DB01 va theo goi dong bo sang DB02. Dau cua phieu nam cung Database voi phieu.

-- ---------------------------------------------------------------- Bang dau
create table qaf.trash (
  kind       text not null check (kind in ('master', 'standard', 'sampling', 'form', 'field')),
  item_id    bigint not null,
  was        text,                                              -- danh muc: trang thai truoc khi xoa, de tra lai khi khoi phuc
  reason     text not null check (btrim(reason) <> ''),
  deleted_by integer not null references qaf.auth_user (id) deferrable initially immediate,
  deleted_at timestamptz not null default clock_timestamp(),
  primary key (kind, item_id)
);
create table qaf.record_trash (
  record_uid uuid primary key,                                  -- mot dau cho ca phieu, gom moi Revision
  reason     text not null check (btrim(reason) <> ''),
  deleted_by integer not null references qaf.auth_user (id) deferrable initially immediate,
  deleted_at timestamptz not null default clock_timestamp()
);
alter table qaf.trash enable row level security;
alter table qaf.record_trash enable row level security;

create function qaf.gone(p_kind text, p_id bigint) returns boolean language sql stable set search_path to qaf, pg_temp as $$ select exists (select 1 from trash where kind = p_kind and item_id = p_id) $$;
create function qaf.alive(p_uid uuid) returns void language plpgsql stable set search_path to qaf, pg_temp as $$
begin if exists (select 1 from record_trash where record_uid = p_uid) then perform refuse('Phiếu này đã bị xóa và đang ở Thùng rác. Người có quyền xóa dữ liệu khôi phục được phiếu.', 'DELETED'); end if; end $$;
create function qaf.gone_note(p_kind text, p_id bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce((select jsonb_build_object('gone', jsonb_build_object('by', username(t.deleted_by), 'at', t.deleted_at, 'reason', t.reason)) from trash t where t.kind = p_kind and t.item_id = p_id), '{}') $$;

-- Muc dang o Thung rac khong sua duoc bang bat ky duong nao, ke ca trang dang mo tu truoc.
create function qaf.qaf_gone_guard() returns trigger language plpgsql set search_path to qaf, pg_temp as $$
begin
  if gone(tg_argv[0], (to_jsonb(new) ->> tg_argv[1])::bigint) then perform refuse('Mục này đã bị xóa và đang ở Thùng rác. Hãy khôi phục trước khi sửa.', 'DELETED'); end if;
  return new;
end $$;
create function qaf.qaf_record_gone_guard() returns trigger language plpgsql set search_path to qaf, pg_temp as $$ begin perform alive(new.record_uid); return new; end $$;
create trigger trg_gone_guard before insert or update on qaf.iqc_record for each row execute function qaf.qaf_record_gone_guard();

create or replace function qaf.core_tables() returns text[]
language sql immutable set search_path to '' as $$
  select array['auth_user', 'auth_permission', 'auth_group', 'auth_group_permissions', 'auth_user_groups', 'user_profile', 'user_factory_scope', 'master_type', 'master_counter', 'master_schema_version', 'master_item', 'master_relation', 'field_library', 'field_version', 'code_counter', 'form', 'form_version', 'sampling_standard', 'sampling_standard_version', 'sampling_code_letter', 'sampling_aql_cell', 'sampling_plan_entry', 'sampling_source_mark', 'standard_set', 'standard_set_version', 'standard_line', 'standard_scope', 'trash']
$$;

do $$
declare k record; v_copy boolean := exists (select 1 from qaf.db_setting where db_code = 'DB02');
begin
  for k in select * from (values ('master_item', 'master', 'id'), ('standard_set', 'standard', 'id'), ('standard_set_version', 'standard', 'standard_set_id'), ('sampling_standard', 'sampling', 'id'), ('sampling_standard_version', 'sampling', 'sampling_standard_id'),
      ('form', 'form', 'id'), ('form_version', 'form', 'form_id'), ('field_library', 'field', 'id'), ('field_version', 'field', 'field_id')) z(tab, kind, col) loop
    execute format('create trigger trg_gone_guard before insert or update on qaf.%I for each row execute function qaf.qaf_gone_guard(%L, %L)', k.tab, k.kind, k.col);
    if v_copy then execute format('alter table qaf.%I disable trigger trg_gone_guard', k.tab); end if;       -- ban sao nhan nguyen ket qua cua DB01
  end loop;
  create trigger trg_core_copy before insert or update or delete or truncate on qaf.trash for each statement execute function qaf.qaf_core_copy();
  create trigger trg_core_lock before insert or update or delete on qaf.trash for each statement execute function qaf.qaf_core_lock();
  create trigger trg_zz_core_note after insert or update or delete on qaf.trash for each row execute function qaf.qaf_core_note();
  if v_copy then alter table qaf.trash disable trigger trg_core_lock; alter table qaf.trash disable trigger trg_zz_core_note; else alter table qaf.trash disable trigger trg_core_copy; end if;
  -- Quyen moi. DB02 khong ghi truc tiep: nhan theo goi dong bo.
  if not v_copy then
    insert into qaf.auth_permission (code, label) values ('core.delete_data', 'Xóa dữ liệu, xem và khôi phục Thùng rác');
    insert into qaf.auth_group (id, name, label) values (22, 'QAF_DATA_DELETE', 'Xóa dữ liệu và khôi phục từ Thùng rác (chỉ giao cho Quản trị hệ thống)');
    insert into qaf.auth_group_permissions select 22, code from qaf.auth_permission where code ~ '\.view_' and code <> 'iqc.view_uat_records' or code = 'core.delete_data';
  end if;
end $$;

-- ---------------------------------------------------------------- Ai la quan tri
create function qaf.is_boss(p_user integer) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select exists (select 1 from auth_user_groups x join auth_group g on g.id = x.group_id join auth_user u on u.id = x.user_id where x.user_id = p_user and u.is_active and g.name = 'QAF_ADMIN') $$;
create function qaf.top_groups(p jsonb) returns text[] language sql immutable set search_path to '' as $$
  select array(select x from jsonb_array_elements_text(coalesce(p -> 'groups', '[]')) x where x in ('QAF_ADMIN', 'QAF_DATA_DELETE') order by 1) $$;

-- ---------------------------------------------------------------- Sua cac ham da co
-- Chi thay dung doan can thay; doan cu khong co dung mot lan thi dung ca lan nang cap.
create function qaf.patch(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare d text := pg_get_functiondef(p_fn); n integer := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
begin
  if n <> 1 then raise exception 'patch %: doan cu co % lan', p_fn, n; end if;
  execute replace(d, p_old, p_new);
end $$;

do $$
declare k record; lost constant text := 'if r.id is null then perform refuse(''Không tìm thấy phiếu này.'', ''NOT_FOUND''); end if;';
begin
  -- Phieu: mo, sua, chuyen buoc, xuat
  for k in select * from unnest(array['qaf.lock_record(bigint)', 'qaf.record_page(integer, bigint, boolean)', 'public.qaf_record_export(bigint, text)']) f loop perform qaf.patch(k.f::regprocedure, lost, lost || ' perform alive(r.record_uid);'); end loop;
  perform qaf.patch('public.qaf_record_history(bigint)', 'select id into o from iqc_record x', 'perform alive(r.record_uid);' || chr(10) || '  select id into o from iqc_record x');
  perform qaf.patch('public.qaf_records_export(bigint[], text, text)', 'where r.id = any(p_ids);', 'where r.id = any(p_ids) and not exists (select 1 from record_trash y where y.record_uid = r.record_uid);');
  -- Phieu: danh sach, viec can lam, dem, tim trung lo, du lieu tong hop
  perform qaf.patch('public.qaf_records(jsonb)', 'where r.data_use = data_use_now()', 'where r.data_use = data_use_now() and not exists (select 1 from record_trash y where y.record_uid = r.record_uid)');
  perform qaf.patch('qaf.work_kind(integer, qaf.iqc_record)', 'if r.status = ''APPROVED'' then', 'if exists (select 1 from record_trash y where y.record_uid = r.record_uid) then return null; end if;' || chr(10) || '  if r.status = ''APPROVED'' then');
  perform qaf.patch('qaf.same_lot(bigint, bigint, text[], boolean, uuid)', 'and r.status <> ''CANCELLED''', 'and r.status <> ''CANCELLED'' and not exists (select 1 from record_trash y where y.record_uid = r.record_uid)');
  perform qaf.patch('qaf.ds_scope(integer, jsonb)', 'where r.data_use = v_use', 'where r.data_use = v_use and not exists (select 1 from record_trash y where y.record_uid = r.record_uid)');
  perform qaf.patch('public.qaf_record_find(text)', 'where record_code = p_code', 'where record_code = p_code and not exists (select 1 from record_trash y where y.record_uid = iqc_record.record_uid)');
  perform qaf.patch('public.qaf_health()', '(select count(*) from iqc_record where revision_no = 1)', '(select count(*) from iqc_record r where r.revision_no = 1 and not exists (select 1 from record_trash y where y.record_uid = r.record_uid))');
  -- Danh muc
  perform qaf.patch('public.qaf_master_list(jsonb)', 'where m.type_prefix = t.prefix
     and (q is null', 'where m.type_prefix = t.prefix and not gone(''master'', m.id)
     and (q is null');
  perform qaf.patch('public.qaf_master_list(jsonb)', 'from master_item g where g.type_prefix = t.group_type)', 'from master_item g where g.type_prefix = t.group_type and not gone(''master'', g.id))');
  perform qaf.patch('public.qaf_links(jsonb)', 'm.type_prefix = coalesce(v_kind, m.type_prefix)
     and (q is null', 'm.type_prefix = coalesce(v_kind, m.type_prefix) and not gone(''master'', m.id)
     and (q is null');
  perform qaf.patch('public.qaf_accounts()', 'where m.type_prefix = ''FAC'')', 'where m.type_prefix = ''FAC'' and not gone(''master'', m.id))');
  perform qaf.patch('public.qaf_standards(jsonb)', 'where m.type_prefix = ''FAC'')', 'where m.type_prefix = ''FAC'' and not gone(''master'', m.id))');
  perform qaf.patch('public.qaf_dataset_choices()', 'where m.type_prefix in (''MGR'', ''BGR''))', 'where m.type_prefix in (''MGR'', ''BGR'') and not gone(''master'', m.id))');
  -- Tieu chuan: khong con duoc chon cho phieu, khong con chan tieu chuan khac cung pham vi
  perform qaf.patch('qaf.qaf_std_scope_guard()', 'new.released := v.status = ''APPROVED'';', 'new.released := v.status = ''APPROVED'' and not gone(''standard'', v.standard_set_id);');
  perform qaf.patch('qaf.resolve_standard(text, bigint, bigint, bigint, bigint, date, bigint)', 'and t.group_code = p_group', 'and t.group_code = p_group and not gone(''standard'', t.id)');
  perform qaf.patch('public.qaf_standards(jsonb)', 'where (q is null or has(s.code, q)', 'where not gone(''standard'', s.id) and (q is null or has(s.code, q)');
  perform qaf.patch('qaf.standards_with(bigint)', 'where v.status = ''APPROVED''', 'where not gone(''standard'', s.id) and v.status = ''APPROVED''');
  perform qaf.patch('public.qaf_sampling_list(jsonb)', 'where exists (select 1 from standard_line l where l.version_id = v.id and l.sampling_method = ''SM01'')', 'where not gone(''standard'', s.id) and exists (select 1 from standard_line l where l.version_id = v.id and l.sampling_method = ''SM01'')');
  perform qaf.patch('public.qaf_sampling(bigint)', 'where x.id <> all(v_left)', 'where not gone(''standard'', t.id) and x.id <> all(v_left)');
  -- Ke hoach lay mau
  perform qaf.patch('public.qaf_sampling_list(jsonb)', 'on v.sampling_standard_id = s.id where q is null or has(s.code, q) or has_plain(s.name, q)', 'on v.sampling_standard_id = s.id where not gone(''sampling'', s.id) and (q is null or has(s.code, q) or has_plain(s.name, q))');
  perform qaf.patch('qaf.open_tables(bigint)', 'v.status = ''APPROVED''', 'v.status = ''APPROVED'' and not gone(''sampling'', s.id)');
  -- Bieu mau
  perform qaf.patch('qaf.pick_form(text)', 'select count(*) into n from form g join form_version v on v.form_id = g.id and v.status = ''EFFECTIVE'' where', 'select count(*) into n from form g join form_version v on v.form_id = g.id and v.status = ''EFFECTIVE'' where not gone(''form'', g.id) and');
  perform qaf.patch('qaf.pick_form(text)', 'select v.* into f from form g join form_version v on v.form_id = g.id and v.status = ''EFFECTIVE'' where', 'select v.* into f from form g join form_version v on v.form_id = g.id and v.status = ''EFFECTIVE'' where not gone(''form'', g.id) and');
  perform qaf.patch('public.qaf_forms(jsonb)', 'select * from form order by', 'select * from form z where not gone(''form'', z.id) order by');
  perform qaf.patch('public.qaf_choices()', 'v.status = ''EFFECTIVE'' where g.module_code = ''M02''', 'v.status = ''EFFECTIVE'' where g.module_code = ''M02'' and not gone(''form'', g.id)');
  perform qaf.patch('public.qaf_choices()', 'from form g where g.module_code = ''M02'')', 'from form g where g.module_code = ''M02'' and not gone(''form'', g.id))');
  perform qaf.patch('public.qaf_dataset_choices()', 'from form g where exists', 'from form g where not gone(''form'', g.id) and exists');
  perform qaf.patch('qaf.form_sources()', 'limit 1) v order by', 'limit 1) v where not gone(''form'', g.id) order by');
  -- Truong: khong con duoc chon; bieu mau va cau truc dang dung van doc duoc
  perform qaf.patch('public.qaf_fields(jsonb)', 'where (q is null or has(b.field_key, q)', 'where not gone(''field'', b.id) and (q is null or has(b.field_key, q)');
  perform qaf.patch('qaf.form_lib()', 'and b.field_key <> ''note''', 'and b.field_key <> ''note'' and not gone(''field'', b.id)');
  perform qaf.patch('public.qaf_structure_form(jsonb)', 'b.field_class = ''BUSINESS''', 'b.field_class = ''BUSINESS'' and not gone(''field'', b.id)');
  perform qaf.patch('qaf.name_conflict(text, bigint)', 'and b.status <> ''RETIRED''', 'and b.status <> ''RETIRED'' and not gone(''field'', b.id)');
  -- Trang chi tiet van mo duoc tu phieu cu, kem dong bao da xoa
  perform qaf.patch('public.qaf_master_item(text)', 'return jsonb_build_object(''code''', 'return gone_note(''master'', m.id) || jsonb_build_object(''code''');
  perform qaf.patch('public.qaf_standard(bigint)', 'return version_words(v)', 'return gone_note(''standard'', s.id) || version_words(v)');
  perform qaf.patch('public.qaf_sampling(bigint)', 'return jsonb_build_object(''id''', 'return gone_note(''sampling'', s.id) || jsonb_build_object(''id''');
  perform qaf.patch('public.qaf_form(jsonb)', 'return jsonb_build_object(', 'return gone_note(''form'', g.id) || jsonb_build_object(');
  perform qaf.patch('public.qaf_field(jsonb)', 'return jsonb_build_object(', 'return gone_note(''field'', b.id) || jsonb_build_object(');

  -- ---------------------------------------------------------------- Tai khoan quan tri tu cap quyen
  perform qaf.patch('public.qaf_account_save(jsonb)', 'before jsonb; now_ jsonb; v_auth uuid;', 'before jsonb; now_ jsonb; v_auth uuid; boss boolean := is_boss(me);');      -- hoi truoc khi ghi: khong tu phong minh lam quan tri
  perform qaf.patch('public.qaf_account_save(jsonb)', '    if (now_ -> ''groups'', now_ -> ''factories'') is distinct from (before -> ''groups'', before -> ''factories'') then
      perform refuse(''Không thể tự đổi vai trò hoặc nhà máy được giao của chính mình. Hãy nhờ một người quản lý tài khoản khác.'');', '    if boss and not now_ -> ''groups'' ? ''QAF_ADMIN'' then perform refuse(''Không thể tự bỏ vai trò Quản trị hệ thống của chính mình. Hãy nhờ một người quản trị khác.''); end if;
    if not boss and (now_ -> ''groups'', now_ -> ''factories'') is distinct from (before -> ''groups'', before -> ''factories'') then
      perform refuse(''Không thể tự đổi vai trò hoặc nhà máy được giao của chính mình. Chỉ tài khoản Quản trị hệ thống tự cấp quyền cho mình được.'');');
  perform qaf.patch('public.qaf_account_save(jsonb)', '  if now_ is distinct from before then', '  if not boss and top_groups(now_) <> top_groups(before) then perform refuse(''Chỉ tài khoản Quản trị hệ thống mới giao hoặc bỏ được vai trò Quản trị hệ thống và quyền xóa dữ liệu.'', ''NOT_ALLOWED''); end if;
  if now_ -> ''groups'' ? ''QAF_DATA_DELETE'' and not now_ -> ''groups'' ? ''QAF_ADMIN'' then perform refuse(''Quyền xóa dữ liệu chỉ giao cho tài khoản có vai trò Quản trị hệ thống.''); end if;
  if now_ is distinct from before then');
  perform qaf.patch('public.qaf_account_gate(text)', '  v_email :=', '  if is_boss(a.id) and not is_boss(u) then perform refuse(''Chỉ tài khoản Quản trị hệ thống mới đặt được mật khẩu cho một tài khoản quản trị khác.'', ''NOT_ALLOWED''); end if;
  v_email :=');
end $$;
drop function qaf.patch(regprocedure, text, text);

-- ---------------------------------------------------------------- Tim muc can xoa
-- p {kind, ref}. ref: so noi bo cua phieu, hoac ma cua danh muc, tieu chuan, ke hoach lay mau, bieu mau, truong.
create function qaf.trash_item(p_kind text, p_ref text, out id bigint, out code text, out name text, out status text) language plpgsql stable set search_path to qaf, pg_temp as $$
begin
  case p_kind
    when 'master' then select m.id, m.master_code, m.name, master_status_name(m.status) into id, code, name, status from master_item m where m.master_code = p_ref;
    when 'standard' then select s.id, s.code, s.name, (select string_agg(v.version_label || ' ' || lower(sv_name(v.status)), ', ' order by v.id) from standard_set_version v where v.standard_set_id = s.id) into id, code, name, status from standard_set s where s.code = p_ref;
    when 'sampling' then select s.id, s.code, s.name, (select string_agg(v.version_label || ' ' || lower(sv_name(v.status)), ', ' order by v.id) from sampling_standard_version v where v.sampling_standard_id = s.id) into id, code, name, status from sampling_standard s where s.code = p_ref;
    when 'form' then select g.id, g.form_code, g.title, (select string_agg(v.version_label || ' ' || lower(form_name('status', v.status)), ', ' order by v.id) from form_version v where v.form_id = g.id) into id, code, name, status from form g where g.form_code = p_ref;
    when 'field' then
      select b.id, b.field_key, (shown_field(b.id)).label, cfg_name('field_status', b.status) into id, code, name, status from field_library b where b.field_key = p_ref;
      if (select b.field_class from field_library b where b.id = trash_item.id) = 'SYSTEM' then perform refuse('Trường hệ thống là một phần của phần mềm (ví dụ Ngày nhận, Nhà máy) nên không xóa được.'); end if;
    else perform refuse('Loại dữ liệu không hợp lệ.');
  end case;
  if id is null then perform refuse('Không tìm thấy mục này.', 'NOT_FOUND'); end if;
end $$;

-- Phieu dai dien cho moi Revision: ban moi nhat.
create function qaf.trash_record(p_id bigint) returns qaf.iqc_record language plpgsql stable set search_path to qaf, pg_temp as $$
declare r iqc_record;
begin
  select y.* into r from iqc_record x join iqc_record y on y.record_uid = x.record_uid where x.id = p_id order by y.revision_no desc limit 1;
  if r.id is null then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  return r;
end $$;

-- So phieu o Database nay dang dung muc do.
create function qaf.trash_records(p_kind text, p_id bigint) returns integer language sql stable set search_path to qaf, pg_temp as $$
  select count(distinct r.record_uid)::integer from iqc_record r where not exists (select 1 from record_trash y where y.record_uid = r.record_uid) and case p_kind
    when 'master' then p_id in (r.factory_id, r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.lid_supplier_org_id, r.lid_manufacturer_org_id, r.qty_uom_id) or exists (select 1 from iqc_indicator_result i where i.record_id = r.id and i.indicator_id = p_id)
      or exists (select 1 from iqc_record_lot l where l.record_id = r.id and l.qty_uom_id = p_id)
    when 'standard' then exists (select 1 from standard_set_version v where v.id = r.standard_set_version_id and v.standard_set_id = p_id)
    when 'sampling' then exists (select 1 from iqc_sampling_applied a join sampling_standard_version v on v.id = a.ss_version_id where a.record_id = r.id and v.sampling_standard_id = p_id)
    when 'form' then exists (select 1 from form_version f where f.id = r.form_version_id and f.form_id = p_id)
    when 'field' then record_values(r.extra) ? (select field_key from field_library where id = p_id) else false end $$;

-- Hoi truoc khi xoa: ten muc va nhung noi dang dung. Trang Web hoi them Database kia de cong so phieu.
create function public.qaf_delete_check(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.delete_data'); r iqc_record; x record; k text := p ->> 'kind'; uses jsonb;
begin
  if k = 'record' then
    r := trash_record((p ->> 'ref')::bigint);
    return jsonb_build_object('code', r.record_code, 'name', (select name from master_item where id = r.package_id), 'status', status_name(r.status), 'revisions', r.revision_no, 'approved', exists (select 1 from iqc_record y where y.record_uid = r.record_uid and y.status in ('APPROVED', 'SUPERSEDED')), 'uses', '[]'::jsonb, 'records', 0);
  end if;
  select * into x from trash_item(k, p ->> 'ref');
  select coalesce(jsonb_agg(jsonb_build_array(z.t, z.n) order by z.o), '[]') into uses from (
    select 1 as o, 'tiêu chuẩn' as t, count(distinct s.id) as n from standard_set s join standard_set_version v on v.standard_set_id = s.id where not gone('standard', s.id) and s.id is distinct from (case when k = 'standard' then x.id end) and (
        k = 'master' and (exists (select 1 from standard_scope c where c.version_id = v.id and x.id in (c.object_id, c.supplier_org_id, c.manufacturer_org_id, c.factory_id)) or exists (select 1 from standard_line l where l.version_id = v.id and x.id in (l.indicator_id, l.uom_id, l.sample_uom_id, l.sample_amount_uom_id)))
        or k = 'sampling' and exists (select 1 from standard_line l join sampling_standard_version w on w.id = l.sampling_standard_version_id where l.version_id = v.id and w.sampling_standard_id = x.id))
    union all select 2, 'biểu mẫu', count(distinct g.id) from form g join form_version f on f.form_id = g.id where not gone('form', g.id) and f.status not in ('SUPERSEDED', 'RETIRED') and (k = 'field' and exists (select 1 from form_items(f) i where i.key = x.code and i.kind = 'field') or k = 'master' and position('"' || x.code || '"' in f.layout::text) > 0)
    union all select 3, 'cấu trúc danh mục', count(*) from master_schema_version s where k = 'field' and s.status <> 'SUPERSEDED' and s.fields @> jsonb_build_array(jsonb_build_object('key', x.code))
    union all select 4, 'liên kết', count(*) from master_relation l where k = 'master' and x.id in (l.from_item_id, l.to_item_id)
    union all select 5, 'mục thuộc nhóm này', count(*) from master_item m where k = 'master' and m.group_id = x.id and not gone('master', m.id)
    union all select 6, 'tài khoản được giao nhà máy này', count(distinct s.user_id) from user_factory_scope s where k = 'master' and s.factory_id = x.id) z where z.n > 0;
  return jsonb_build_object('code', x.code, 'name', x.name, 'status', x.status, 'uses', uses, 'records', trash_records(k, x.id));
end $$;

-- ---------------------------------------------------------------- Xoa va khoi phuc
create function public.qaf_delete(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.delete_data'); r iqc_record; x record; k text := p ->> 'kind'; why text := squash(p ->> 'reason'); w text;
begin
  if why is null then perform refuse('Hãy ghi lý do xóa.'); elsif length(why) > 1000 then perform refuse('Lý do xóa: tối đa 1000 ký tự.'); end if;
  if k = 'record' then
    if exists (select 1 from db_setting where mode = 'READ_ONLY') then perform refuse('Database này đang ở chế độ chỉ đọc nên chưa xóa được.', 'DB_READ_ONLY'); end if;
    r := trash_record((p ->> 'ref')::bigint);
    perform 1 from iqc_record y where y.record_uid = r.record_uid order by y.id for update;                 -- cho nguoi dang luu phieu nay xong da
    r := trash_record(r.id);
    if exists (select 1 from record_trash where record_uid = r.record_uid) then perform refuse('Phiếu này đã ở Thùng rác.', 'DELETED'); end if;
    insert into record_trash (record_uid, reason, deleted_by) values (r.record_uid, why, u);
    perform audit(u, 'TRASH', 'iqc_record', record_label(r.record_code, r.revision_no), jsonb_build_object('status', r.status, 'revisions', r.revision_no), jsonb_build_object('reason', why));
    return jsonb_build_object('code', r.record_code);
  end if;
  perform need_core();
  select * into x from trash_item(k, p ->> 'ref');
  case k when 'master' then perform 1 from master_item z where z.id = x.id for update; when 'standard' then perform 1 from standard_set z where z.id = x.id for update; when 'sampling' then perform 1 from sampling_standard z where z.id = x.id for update;
    when 'form' then perform 1 from form z where z.id = x.id for update; else perform 1 from field_library z where z.id = x.id for update; end case;
  if gone(k, x.id) then perform refuse('Mục này đã ở Thùng rác.', 'DELETED'); end if;
  if k = 'master' then                                                            -- ngung dung truoc, nho vay moi noi chon danh muc deu khong con thay
    select z.status into w from master_item z where z.id = x.id;
    update master_item z set status = 'RETIRED', updated_by = u, updated_at = clock_timestamp() where z.id = x.id;
  end if;
  insert into trash (kind, item_id, was, reason, deleted_by) values (k, x.id, w, why, u);
  if k = 'standard' then update standard_scope s set released = s.released where s.version_id in (select v.id from standard_set_version v where v.standard_set_id = x.id); end if;       -- trigger tinh lai released
  perform audit(u, 'TRASH', 'trash', k || ' ' || x.code, jsonb_build_object('name', x.name, 'status', x.status), jsonb_build_object('reason', why));
  return jsonb_build_object('code', x.code);
end $$;

create function public.qaf_restore(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.delete_data'); r iqc_record; x record; k text := p ->> 'kind'; t trash;
begin
  if k = 'record' then
    if exists (select 1 from db_setting where mode = 'READ_ONLY') then perform refuse('Database này đang ở chế độ chỉ đọc nên chưa khôi phục được.', 'DB_READ_ONLY'); end if;
    r := trash_record((p ->> 'ref')::bigint);
    delete from record_trash where record_uid = r.record_uid;
    if not found then perform refuse('Phiếu này không còn ở Thùng rác.', 'STALE'); end if;
    perform audit(u, 'RESTORE', 'iqc_record', record_label(r.record_code, r.revision_no), null, jsonb_build_object('status', r.status));
    return jsonb_build_object('code', r.record_code);
  end if;
  perform need_core();
  select * into x from trash_item(k, p ->> 'ref');
  delete from trash z where z.kind = k and z.item_id = x.id returning * into t;
  if t.kind is null then perform refuse('Mục này không còn ở Thùng rác.', 'STALE'); end if;
  if k = 'field' and exists (select 1 from field_library b where b.id = x.id and b.status <> 'RETIRED') and name_conflict((shown_field(x.id)).label, x.id) is not null then
    perform refuse(format('Không khôi phục được %s. %s', x.code, name_conflict((shown_field(x.id)).label, x.id)));
  end if;
  begin
    if k = 'master' then update master_item z set status = t.was, updated_by = u, updated_at = clock_timestamp() where z.id = x.id;
    elsif k = 'standard' then update standard_scope s set released = s.released where s.version_id in (select v.id from standard_set_version v where v.standard_set_id = x.id); end if;
  exception
    when unique_violation then perform refuse(format('Không khôi phục được %s: đã có mục khác cùng tên “%s” đang dùng. Hãy đổi tên hoặc xóa mục kia trước.', x.code, x.name));
    when exclusion_violation then perform refuse(format('Không khôi phục được %s: đã có tiêu chuẩn khác đang áp dụng cho cùng đối tượng, cùng phạm vi và cùng thời gian. Hãy kết thúc hoặc xóa tiêu chuẩn kia trước.', x.code));
  end;
  perform audit(u, 'RESTORE', 'trash', k || ' ' || x.code, null, jsonb_build_object('name', x.name));
  return jsonb_build_object('code', x.code);
end $$;

-- p {limit}. DB02 chi tra phieu cua no: dau cua muc dung chung doc o DB01.
create function public.qaf_trash(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.delete_data'); n integer := least(greatest(coalesce((p ->> 'limit')::integer, 100), 1), 500); v_home boolean := exists (select 1 from db_setting where db_code = 'DB01'); rows_ jsonb; total bigint;
begin
  with all_ as (
    select 'record' as kind, r.id::text as ref, r.record_code::text as code, o.name::text as name, status_name(r.status) as status, t.reason, t.deleted_by, t.deleted_at from record_trash t
      cross join lateral (select y.* from iqc_record y where y.record_uid = t.record_uid order by y.revision_no desc limit 1) r left join master_item o on o.id = r.package_id
    union all
    select t.kind, coalesce(m.master_code, s.code, a.code, g.form_code, b.field_key), coalesce(m.master_code, s.code, a.code, g.form_code, b.field_key), coalesce(m.name, s.name, a.name, g.title, (shown_field(b.id)).label), null, t.reason, t.deleted_by, t.deleted_at
      from trash t left join master_item m on t.kind = 'master' and m.id = t.item_id left join standard_set s on t.kind = 'standard' and s.id = t.item_id left join sampling_standard a on t.kind = 'sampling' and a.id = t.item_id
        left join form g on t.kind = 'form' and g.id = t.item_id left join field_library b on t.kind = 'field' and b.id = t.item_id where v_home)
  select (select count(*) from all_), (select coalesce(jsonb_agg(jsonb_build_object('kind', z.kind, 'ref', z.ref, 'code', z.code, 'name', z.name, 'status', z.status, 'reason', z.reason, 'by', username(z.deleted_by), 'at', z.deleted_at) order by z.deleted_at desc, z.ref), '[]') from (select * from all_ order by deleted_at desc, ref limit n) z) into total, rows_;
  return jsonb_build_object('db', (select db_code from db_setting), 'total', total, 'rows', rows_,
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', z.at, 'by', z.username, 'action', z.action, 'what', z.entity_id, 'record', z.entity = 'iqc_record', 'reason', z.after ->> 'reason') order by z.at desc, z.id desc), '[]')
      from (select * from audit_log where action in ('TRASH', 'RESTORE') order by at desc, id desc limit 100) z));
end $$;

revoke all on qaf.trash, qaf.record_trash from public, anon, authenticated;
revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_delete_check(jsonb)', 'qaf_delete(jsonb)', 'qaf_restore(jsonb)', 'qaf_trash(jsonb)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon;';
    execute 'grant execute on function public.' || f || ' to authenticated;';
  end loop;
end $$;
