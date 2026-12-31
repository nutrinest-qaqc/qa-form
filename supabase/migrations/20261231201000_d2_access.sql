-- D2 phan 2: danh sach quyen, vai tro va cac ham kiem tra nguoi dung.
-- Quy tac giong ban tren may: vai tro cho quyen, nha may duoc giao thu hep quyen do. Khong co tai khoan "duoc lam tat ca".

alter table qaf.db_setting add column login_domain text not null default 'qaform.test';   -- go ADMIN tuc la admin@qaform.test

insert into qaf.auth_permission (code, label) values
  ('core.configure_storage', 'Sửa hạn mức và giả định dung lượng'),
  ('core.manage_accounts', 'Quản lý tài khoản'),
  ('core.monitor_storage', 'Xem và đo dung lượng'),
  ('fieldlib.add_fielddefinition', 'Thêm trường'),
  ('fieldlib.add_fieldversion', 'Thêm phiên bản trường'),
  ('fieldlib.change_fieldversion', 'Sửa phiên bản trường'),
  ('fieldlib.check_field', 'Kiểm tra trường dữ liệu'),
  ('fieldlib.release_field', 'Phê duyệt và phát hành trường dữ liệu'),
  ('fieldlib.retire_field', 'Ngừng sử dụng trường dữ liệu'),
  ('fieldlib.view_fielddefinition', 'Xem trường'),
  ('fieldlib.view_fieldversion', 'Xem phiên bản trường'),
  ('formcfg.add_form', 'Thêm biểu mẫu'),
  ('formcfg.add_formversion', 'Thêm phiên bản biểu mẫu'),
  ('formcfg.change_form', 'Sửa biểu mẫu'),
  ('formcfg.change_formversion', 'Sửa phiên bản biểu mẫu'),
  ('formcfg.release_form', 'Phát hành phiên bản biểu mẫu'),
  ('formcfg.view_form', 'Xem biểu mẫu'),
  ('formcfg.view_formversion', 'Xem phiên bản biểu mẫu'),
  ('iqc.add_iqcrecord', 'Thêm phiếu IQC'),
  ('iqc.approve_record', 'Phê duyệt phiếu IQC'),
  ('iqc.cancel_record', 'Hủy phiếu IQC chưa duyệt'),
  ('iqc.change_iqcrecord', 'Sửa phiếu IQC'),
  ('iqc.check_record', 'Giám sát phiếu IQC'),
  ('iqc.export_dataset', 'Xuất dữ liệu tổng hợp (phiên bản hiện hành)'),
  ('iqc.export_dataset_history', 'Xuất dữ liệu tổng hợp mọi phiên bản phiếu'),
  ('iqc.reopen_record', 'Mở lại phiếu IQC đã duyệt'),
  ('iqc.submit_record', 'Nộp phiếu IQC'),
  ('iqc.view_iqcrecord', 'Xem phiếu IQC'),
  ('iqc.view_uat_records', 'Xem và xuất riêng phiếu UAT sau khi vận hành chính thức'),
  ('masterdata.add_masteritem', 'Thêm danh mục'),
  ('masterdata.add_masterrelation', 'Thêm liên kết danh mục'),
  ('masterdata.add_masterschemaversion', 'Thêm cấu trúc danh mục'),
  ('masterdata.change_masteritem', 'Sửa danh mục'),
  ('masterdata.change_masterrelation', 'Sửa liên kết danh mục'),
  ('masterdata.change_masterschemaversion', 'Sửa cấu trúc danh mục'),
  ('masterdata.check_schema', 'Kiểm tra cấu trúc Master'),
  ('masterdata.release_schema', 'Phê duyệt và phát hành cấu trúc Master'),
  ('masterdata.view_masteritem', 'Xem danh mục'),
  ('masterdata.view_masterrelation', 'Xem liên kết danh mục'),
  ('masterdata.view_masterschemaversion', 'Xem cấu trúc danh mục'),
  ('standards.add_par_uom', 'Thêm nhanh chỉ tiêu (PAR) và đơn vị (UOM) từ màn hình tiêu chuẩn'),
  ('standards.add_samplingplanentry', 'Thêm dòng kế hoạch lấy mẫu'),
  ('standards.add_samplingstandard', 'Thêm kế hoạch lấy mẫu'),
  ('standards.add_samplingstandardversion', 'Thêm phiên bản kế hoạch lấy mẫu'),
  ('standards.add_standardline', 'Thêm chỉ tiêu của tiêu chuẩn'),
  ('standards.add_standardset', 'Thêm bộ tiêu chuẩn'),
  ('standards.add_standardsetversion', 'Thêm phiên bản tiêu chuẩn'),
  ('standards.approve_standard', 'Duyệt bộ tiêu chuẩn và tiêu chuẩn lấy mẫu'),
  ('standards.change_samplingplanentry', 'Sửa dòng kế hoạch lấy mẫu'),
  ('standards.change_samplingstandard', 'Sửa kế hoạch lấy mẫu'),
  ('standards.change_samplingstandardversion', 'Sửa phiên bản kế hoạch lấy mẫu'),
  ('standards.change_standardline', 'Sửa chỉ tiêu của tiêu chuẩn'),
  ('standards.change_standardset', 'Sửa bộ tiêu chuẩn'),
  ('standards.change_standardsetversion', 'Sửa phiên bản tiêu chuẩn'),
  ('standards.view_samplingplanentry', 'Xem dòng kế hoạch lấy mẫu'),
  ('standards.view_samplingstandard', 'Xem kế hoạch lấy mẫu'),
  ('standards.view_samplingstandardversion', 'Xem phiên bản kế hoạch lấy mẫu'),
  ('standards.view_standardline', 'Xem chỉ tiêu của tiêu chuẩn'),
  ('standards.view_standardset', 'Xem bộ tiêu chuẩn'),
  ('standards.view_standardsetversion', 'Xem phiên bản tiêu chuẩn');

insert into qaf.auth_group (id, name, label) values
  (1, 'QAF_ADMIN', 'Quản trị hệ thống'),
  (2, 'QAF_MASTER_EDITOR', 'Nhập và sửa Master Data'),
  (3, 'QAF_VIEWER', 'Chỉ xem'),
  (4, 'QAF_INSPECTOR', 'Người kiểm tra'),
  (5, 'QAF_SUPERVISOR', 'Người giám sát'),
  (6, 'QAF_APPROVER', 'Người phê duyệt'),
  (7, 'QAF_STD_AUTHOR', 'Soạn tiêu chuẩn và biểu mẫu'),
  (8, 'QAF_QA_MANAGER', 'Quản lý QA (duyệt tiêu chuẩn/biểu mẫu, mở lại hồ sơ)'),
  (9, 'QAF_CONFIG_AUTHOR', 'Soạn cấu hình (thư viện trường, cấu trúc Master)'),
  (10, 'QAF_CONFIG_ADMIN', 'Quản trị cấu hình (kiểm tra, phát hành trường và cấu trúc Master)'),
  (11, 'QAF_ACCOUNTS', 'Chỉ quản trị tài khoản hệ thống'),
  (12, 'QAF_FIELD_AUTHOR', 'Thư viện trường: soạn'),
  (13, 'QAF_FIELD_ADMIN', 'Thư viện trường: kiểm tra, phát hành, ngừng dùng'),
  (14, 'QAF_SCHEMA_AUTHOR', 'Cấu trúc Master: soạn'),
  (15, 'QAF_SCHEMA_ADMIN', 'Cấu trúc Master: kiểm tra, phát hành'),
  (16, 'QAF_STANDARD_AUTHOR', 'Tiêu chuẩn và lấy mẫu: soạn'),
  (17, 'QAF_STANDARD_APPROVER', 'Tiêu chuẩn và lấy mẫu: kiểm tra, phê duyệt'),
  (18, 'QAF_FORM_AUTHOR', 'Biểu mẫu: soạn'),
  (19, 'QAF_FORM_RELEASER', 'Biểu mẫu: phát hành'),
  (20, 'QAF_RECORD_REOPEN', 'Phiếu: mở lại phiếu đã phê duyệt'),
  (21, 'QAF_DATA_EXPORT', 'Phiếu: xuất dữ liệu tổng hợp');
alter table qaf.auth_group alter column id restart with 101;

-- Vai tro nao cung xem duoc du lieu chung
insert into qaf.auth_group_permissions select g.id, p.code from qaf.auth_group g, qaf.auth_permission p where p.code ~ '\.view_' and p.code <> 'iqc.view_uat_records';
insert into qaf.auth_group_permissions
select g.id, x.perm from (values
  ('QAF_ADMIN', 'core.configure_storage core.manage_accounts core.monitor_storage masterdata.add_masteritem masterdata.add_masterrelation masterdata.change_masteritem masterdata.change_masterrelation'),
  ('QAF_MASTER_EDITOR', 'masterdata.add_masteritem masterdata.add_masterrelation masterdata.change_masteritem masterdata.change_masterrelation'),
  ('QAF_INSPECTOR', 'iqc.add_iqcrecord iqc.cancel_record iqc.change_iqcrecord iqc.submit_record'),
  ('QAF_SUPERVISOR', 'iqc.check_record'),
  ('QAF_APPROVER', 'iqc.approve_record'),
  ('QAF_STD_AUTHOR', 'formcfg.add_form formcfg.add_formversion formcfg.change_form formcfg.change_formversion standards.add_par_uom standards.add_samplingplanentry standards.add_samplingstandard standards.add_samplingstandardversion standards.add_standardline standards.add_standardset standards.add_standardsetversion standards.change_samplingplanentry standards.change_samplingstandard standards.change_samplingstandardversion standards.change_standardline standards.change_standardset standards.change_standardsetversion'),
  ('QAF_QA_MANAGER', 'formcfg.release_form iqc.export_dataset iqc.export_dataset_history iqc.reopen_record iqc.view_uat_records standards.approve_standard'),
  ('QAF_CONFIG_AUTHOR', 'fieldlib.add_fielddefinition fieldlib.add_fieldversion fieldlib.change_fieldversion masterdata.add_masterschemaversion masterdata.change_masterschemaversion'),
  ('QAF_CONFIG_ADMIN', 'fieldlib.add_fielddefinition fieldlib.add_fieldversion fieldlib.change_fieldversion fieldlib.check_field fieldlib.release_field fieldlib.retire_field masterdata.add_masterschemaversion masterdata.change_masterschemaversion masterdata.check_schema masterdata.release_schema'),
  ('QAF_ACCOUNTS', 'core.manage_accounts'),
  ('QAF_FIELD_AUTHOR', 'fieldlib.add_fielddefinition fieldlib.add_fieldversion fieldlib.change_fieldversion'),
  ('QAF_FIELD_ADMIN', 'fieldlib.add_fielddefinition fieldlib.add_fieldversion fieldlib.change_fieldversion fieldlib.check_field fieldlib.release_field fieldlib.retire_field'),
  ('QAF_SCHEMA_AUTHOR', 'masterdata.add_masterschemaversion masterdata.change_masterschemaversion'),
  ('QAF_SCHEMA_ADMIN', 'masterdata.add_masterschemaversion masterdata.change_masterschemaversion masterdata.check_schema masterdata.release_schema'),
  ('QAF_STANDARD_AUTHOR', 'standards.add_par_uom standards.add_samplingplanentry standards.add_samplingstandard standards.add_samplingstandardversion standards.add_standardline standards.add_standardset standards.add_standardsetversion standards.change_samplingplanentry standards.change_samplingstandard standards.change_samplingstandardversion standards.change_standardline standards.change_standardset standards.change_standardsetversion'),
  ('QAF_STANDARD_APPROVER', 'standards.approve_standard'),
  ('QAF_FORM_AUTHOR', 'formcfg.add_form formcfg.add_formversion formcfg.change_form formcfg.change_formversion'),
  ('QAF_FORM_RELEASER', 'formcfg.release_form'),
  ('QAF_RECORD_REOPEN', 'iqc.reopen_record'),
  ('QAF_DATA_EXPORT', 'iqc.export_dataset iqc.export_dataset_history')) v(grp, perms) join qaf.auth_group g on g.name = v.grp cross join lateral unnest(string_to_array(v.perms, ' ')) x(perm);

-- ---------------------------------------------------------------- Tra loi loi
-- Trinh duyet doc: message = cau cho nguoi dung, hint = ma de chuong trinh xu ly, details = phan kem theo (json).
create function qaf.refuse(p_message text, p_code text default 'REFUSED', p_details jsonb default null) returns void
language plpgsql set search_path to qaf, pg_temp as $$
begin
  raise exception using message = p_message, hint = p_code, detail = coalesce(p_details::text, ''),
    errcode = case when p_code in ('NOT_SIGNED_IN', 'NOT_ALLOWED') then '42501' else 'P0001' end;
end $$;

-- ---------------------------------------------------------------- Ai dang goi
-- Chi nhan ma dang nhap do DB01 cap, cho tai khoan dang hoat dong. Khoa tai khoan co tac dung ngay o lan goi ke tiep.
create function qaf.uid() returns integer
language plpgsql stable set search_path to qaf, pg_temp as $$
declare
  j jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  u integer;
begin
  if not exists (select 1 from db_setting s where s.issuer = j ->> 'iss') or j ->> 'role' is distinct from 'authenticated' then
    perform refuse('Bạn chưa đăng nhập.', 'NOT_SIGNED_IN');
  end if;
  select a.id into u from auth_user a join user_profile p on p.user_id = a.id
   where a.auth_uid::text = j ->> 'sub' and a.is_active and p.is_active_business
     and not (p.uat_only and exists (select 1 from qaf_environment e where e.stage = 'LIVE'));
  if u is null then
    perform refuse('Tài khoản này không được dùng QA-FORM hoặc đã bị khóa.', 'NOT_SIGNED_IN');
  end if;
  return u;
end $$;

create function qaf.has_perm(p_user integer, p_perm text) returns boolean
language sql stable set search_path to qaf, pg_temp as $$
  select exists (select 1 from auth_user_groups g join auth_group_permissions x on x.group_id = g.group_id
                  join auth_user u on u.id = g.user_id where g.user_id = p_user and u.is_active and x.permission = p_perm)
$$;

-- Quyen nao thuoc viec nao (UP04, QD243). Quyen khong co trong danh sach thi khong bi thu hep theo nha may.
create function qaf.duty_of(p_perm text) returns text
language sql immutable set search_path to '' as $$
  select case p_perm when 'iqc.add_iqcrecord' then 'ENTRY' when 'iqc.change_iqcrecord' then 'ENTRY' when 'iqc.submit_record' then 'ENTRY' when 'iqc.cancel_record' then 'ENTRY'
                     when 'iqc.check_record' then 'CHECK' when 'iqc.approve_record' then 'APPROVE' when 'iqc.reopen_record' then 'REOPEN' end
$$;

-- Duoc lam viec nay tai nha may nay: can ca quyen cua vai tro lan nha may duoc giao cho dung viec do.
create function qaf.may(p_user integer, p_perm text, p_factory bigint) returns boolean
language sql stable set search_path to qaf, pg_temp as $$
  select has_perm(p_user, p_perm) and exists (select 1 from user_factory_scope s where s.user_id = p_user and s.factory_id = p_factory and s.duty = duty_of(p_perm))
$$;

create function qaf.need(p_perm text) returns integer
language plpgsql stable set search_path to qaf, pg_temp as $$
declare u integer := uid();
begin
  if not has_perm(u, p_perm) then perform refuse('Bạn không có quyền thực hiện việc này.', 'NOT_ALLOWED'); end if;
  return u;
end $$;

-- Danh muc, tieu chuan, bieu mau, tai khoan chi sua o DB01.
create function qaf.need_core() returns void
language plpgsql stable set search_path to qaf, pg_temp as $$
begin
  if not exists (select 1 from db_setting where db_code = 'DB01' and mode <> 'READ_ONLY') then
    perform refuse('Dữ liệu dùng chung chỉ sửa được tại Database chính.', 'CORE_READ_ONLY');
  end if;
end $$;

create function qaf.audit(p_user integer, p_action text, p_entity text, p_id text, p_before jsonb default null, p_after jsonb default null) returns void
language sql set search_path to qaf, pg_temp as $$
  insert into audit_log (at, username, action, entity, entity_id, before, after)
  select clock_timestamp(), u.username, p_action, p_entity, p_id, p_before, p_after from auth_user u where u.id = p_user
$$;

-- ---------------------------------------------------------------- Dung luong
-- Cong ca hai Database mau cua may chu, vi Supabase tinh nhu vay vao han muc.
create function qaf.used_mb() returns numeric
language sql stable set search_path to qaf, pg_temp as $$
  select round(sum(pg_database_size(oid)) / 1048576.0, 1) from pg_database where has_database_privilege(oid, 'connect')
$$;

-- ---------------------------------------------------------------- Ham mo cho trang Web
create function public.qaf_health() returns jsonb
language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare s db_setting; mb numeric := used_mb(); v text;
begin
  perform uid();
  select * into s from db_setting;
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    execute 'select max(version) from supabase_migrations.schema_migrations' into v;
  end if;
  return jsonb_build_object('db', s.db_code, 'mode', s.mode, 'stage', (select stage from qaf_environment), 'limit_mb', s.limit_mb, 'used_mb', mb,
    'used_pct', round(mb * 100 / s.limit_mb, 1), 'can_create', s.mode = 'OPEN' and mb * 100 / s.limit_mb < 85,
    'records', (select count(*) from iqc_record where revision_no = 1), 'schema', v);
end $$;

create function public.qaf_me() returns jsonb
language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := uid();
begin
  return (select jsonb_build_object('id', a.id, 'username', a.username, 'name', p.display_name, 'job', p.job_title,
      'roles', (select coalesce(jsonb_agg(g.label order by g.id), '[]') from auth_user_groups x join auth_group g on g.id = x.group_id where x.user_id = u),
      'perms', (select coalesce(jsonb_agg(distinct x.permission), '[]') from auth_user_groups g join auth_group_permissions x on x.group_id = g.group_id where g.user_id = u),
      'factories', (select coalesce(jsonb_agg(jsonb_build_object('duty', s.duty, 'factory', s.factory_id)), '[]') from user_factory_scope s where s.user_id = u))
    from auth_user a join user_profile p on p.user_id = a.id where a.id = u);
end $$;

-- ---------------------------------------------------------------- Quan ly tai khoan
create function qaf.account_state(p_user integer) returns jsonb
language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('active', a.is_active, 'display_name', p.display_name, 'job_title', p.job_title, 'uat_only', p.uat_only,
    'groups', (select coalesce(jsonb_agg(g.name order by g.id), '[]') from auth_user_groups x join auth_group g on g.id = x.group_id where x.user_id = a.id),
    'factories', (select coalesce(jsonb_object_agg(d.duty, d.codes), '{}') from (select s.duty, jsonb_agg(m.master_code order by m.master_code) codes
                    from user_factory_scope s join master_item m on m.id = s.factory_id where s.user_id = a.id group by s.duty) d))
  from auth_user a join user_profile p on p.user_id = a.id where a.id = p_user
$$;

create function public.qaf_accounts() returns jsonb
language plpgsql stable security definer set search_path to qaf, pg_temp as $$
begin
  perform need('core.manage_accounts');
  return jsonb_build_object(
    'accounts', (select coalesce(jsonb_agg(account_state(a.id) || jsonb_build_object('id', a.id, 'username', a.username, 'can_sign_in', a.auth_uid is not null) order by lower(a.username)), '[]') from auth_user a),
    'groups', (select jsonb_agg(jsonb_build_object('name', g.name, 'label', g.label,
                 'duties', (select coalesce(jsonb_agg(distinct duty_of(x.permission)), '[]') from auth_group_permissions x where x.group_id = g.id
                             and x.permission in ('iqc.change_iqcrecord', 'iqc.check_record', 'iqc.approve_record', 'iqc.reopen_record'))) order by g.id) from auth_group g),
    'factories', (select coalesce(jsonb_agg(jsonb_build_object('code', m.master_code, 'name', m.name, 'status', m.status) order by m.master_code), '[]') from master_item m where m.type_prefix = 'FAC'));
end $$;

create function qaf.scope_of(p jsonb) returns table (duty text, factory_id bigint)
language sql stable set search_path to qaf, pg_temp as $$
  select d.key, m.id from jsonb_each(coalesce(p -> 'factories', '{}')) d cross join lateral jsonb_array_elements_text(d.value) c
    join master_item m on m.master_code = c.value and m.type_prefix = 'FAC'
$$;

-- p: id (trong khi tao moi), username, display_name, job_title, active, uat_only, groups [ten], factories {viec: [ma nha may]}
create function public.qaf_account_save(p jsonb) returns jsonb
language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  me integer := need('core.manage_accounts');
  u integer := (p ->> 'id')::integer;
  v_name text := btrim(coalesce(p ->> 'username', ''));
  v_show text := btrim(coalesce(p ->> 'display_name', ''));
  v_groups text[] := array(select jsonb_array_elements_text(coalesce(p -> 'groups', '[]')));
  before jsonb; now_ jsonb; v_auth uuid;
begin
  perform need_core();
  if v_show = '' or length(v_show) > 200 then perform refuse('Họ tên hiển thị: bắt buộc, tối đa 200 ký tự.'); end if;
  if exists (select 1 from unnest(v_groups) x where not exists (select 1 from auth_group g where g.name = x)) then perform refuse('Vai trò không tồn tại.'); end if;
  if u is null then
    if v_name !~ '^[A-Za-z0-9._-]{2,50}$' then perform refuse('Tên đăng nhập: từ 2 đến 50 ký tự, chỉ gồm chữ không dấu, số, dấu chấm, gạch dưới, gạch ngang.'); end if;
    if exists (select 1 from auth_user where lower(username) = lower(v_name)) then perform refuse('Tên đăng nhập đã tồn tại.'); end if;
    insert into auth_user (username) values (v_name) returning id into u;
    insert into user_profile (user_id, display_name) values (u, v_show);
  else
    perform 1 from auth_user where id = u for update;
    if not found then perform refuse('Không tìm thấy tài khoản.'); end if;
    select username into v_name from auth_user where id = u;
    before := account_state(u);
  end if;
  update auth_user a set is_active = coalesce((p ->> 'active')::boolean, true),
    auth_uid = coalesce(a.auth_uid, (select x.id from auth.users x, db_setting s where lower(x.email) = lower(a.username) || '@' || s.login_domain)) where a.id = u returning auth_uid into v_auth;
  update user_profile set display_name = v_show, job_title = nullif(btrim(coalesce(p ->> 'job_title', '')), ''), uat_only = coalesce((p ->> 'uat_only')::boolean, false),
    is_active_business = coalesce((p ->> 'active')::boolean, true) where user_id = u;
  delete from auth_user_groups x where x.user_id = u and not exists (select 1 from auth_group g where g.id = x.group_id and g.name = any(v_groups));
  insert into auth_user_groups (user_id, group_id) select u, g.id from auth_group g where g.name = any(v_groups) on conflict do nothing;
  delete from user_factory_scope s where s.user_id = u and not exists (select 1 from scope_of(p) w where w.duty = s.duty and w.factory_id = s.factory_id);
  -- Chi giao moi tai nha may dang dung; noi da giao truoc do thi giu nguoi giao va ngay giao cu.
  insert into user_factory_scope (user_id, duty, factory_id, granted_by) select u, w.duty, w.factory_id, me from scope_of(p) w join master_item m on m.id = w.factory_id
    where m.status = 'ACTIVE' on conflict on constraint uq_factory_scope do nothing;
  now_ := account_state(u);
  if u = me then
    if not (now_ ->> 'active')::boolean then perform refuse('Không thể tự khóa tài khoản của chính mình.'); end if;
    if (now_ -> 'groups', now_ -> 'factories') is distinct from (before -> 'groups', before -> 'factories') then
      perform refuse('Không thể tự đổi vai trò hoặc nhà máy được giao của chính mình. Hãy nhờ một người quản lý tài khoản khác.');
    end if;
  end if;
  if now_ is distinct from before then
    perform audit(me, case when before is null then 'CREATE' else 'UPDATE' end, 'account', v_name, before, now_);
  end if;
  return now_ || jsonb_build_object('id', u, 'username', v_name, 'can_sign_in', v_auth is not null);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
revoke all on function public.qaf_health(), public.qaf_me(), public.qaf_accounts(), public.qaf_account_save(jsonb) from public, anon;
grant execute on function public.qaf_health(), public.qaf_me(), public.qaf_accounts(), public.qaf_account_save(jsonb) to authenticated;

-- ---------------------------------------------------------------- Hai project thu dang co san phan khai bao cua D1: dung lai, khong phai chay tay
do $$
declare d record; u integer;
begin
  if to_regclass('d1.setting') is null then return; end if;
  for d in execute 'select s.db_code, s.issuer, a.user_id from d1.setting s left join d1.app_user a on a.active' loop
    if d.user_id is not null then
      insert into qaf.auth_user (username, auth_uid) values ('ADMIN', d.user_id) returning id into u;
      insert into qaf.user_profile (user_id, display_name) values (u, 'Quản trị');
      insert into qaf.auth_user_groups select u, id from qaf.auth_group where name = 'QAF_ADMIN';
    end if;
    perform qaf.setup(d.db_code, replace(d.issuer, '/auth/v1', ''), 'FAKE');
    exit;
  end loop;
end $$;
