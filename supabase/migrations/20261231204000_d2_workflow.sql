-- D2 phan 4b: nop, giam sat, phe duyet, tra lai, huy, mo lai. Ba nguoi khac nhau (GP08); nguoi giam sat va phe duyet chi xac nhan hoac tra lai, khong doi ket luan.

-- ---------------------------------------------------------------- Quyen tren mot phieu
create function qaf.not_independent(p_user integer, r qaf.iqc_record) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when r.created_by = p_user then 'Bạn không được giám sát/phê duyệt hồ sơ do chính mình lập.'
              when exists (select 1 from record_confirmation c where c.record_id = r.id and c.user_id = p_user and (c.round_no = r.confirm_round or c.level = 1))
              then 'Người kiểm tra, người giám sát và người phê duyệt phải là ba người khác nhau; bạn đã xác nhận một cấp của hồ sơ này.' end $$;

-- Vi sao khong ai xac nhan duoc phieu nay nhu hien co; van tra lai duoc.
create function qaf.stopper(r qaf.iqc_record) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when not exists (select 1 from iqc_conclusion c where c.record_id = r.id and c.final is not null)
              then 'Phiếu được nộp trước khi có quy định người nhập chọn kết luận nên chưa có kết luận. Chỉ có thể trả lại để người nhập chọn kết luận rồi nộp lại.'
              when r.status = 'CHECKED' and exists (select 1 from standard_set_version v where v.id = r.standard_set_version_id and v.status <> 'APPROVED')
              then format('Tiêu chuẩn %s của phiếu đã bị thu hồi. Hãy trả lại phiếu để người lập chọn lại tiêu chuẩn.', version_label(r.standard_set_version_id)) end $$;

-- Vi sao buoc ke tiep cua phieu khong mo cho tai khoan nay; rong: duoc lam, hoac khong co viec gi dang cho.
create function qaf.why_not(p_user integer, r qaf.iqc_record) returns text language plpgsql stable set search_path to qaf, pg_temp as $$
declare place text; perm text; duty text;
begin
  select case when lower(m.name) like 'nhà máy%' then m.name else 'nhà máy ' || m.name end into place from master_item m where m.id = r.factory_id;
  if editable(r.status) then
    if not has_perm(p_user, 'iqc.change_iqcrecord') or can_edit(p_user, r) then return ''; end if;
    if r.revision_no = 1 and r.created_by <> p_user then return 'Phiếu đang do người khác nhập nên chỉ xem được.'; end if;
    return format('Bạn có quyền nhập liệu nhưng chưa được giao %s nên chỉ xem được phiếu này.', place);
  end if;
  if r.status = 'SUBMITTED' then perm := 'iqc.check_record'; duty := 'giám sát'; elsif r.status = 'CHECKED' then perm := 'iqc.approve_record'; duty := 'phê duyệt'; else return ''; end if;
  if not has_perm(p_user, perm) then return format('Phiếu đang chờ người %s của %s. Tài khoản này không có quyền %s phiếu.', duty, place, duty); end if;
  if not may(p_user, perm, r.factory_id) then return format('Bạn có quyền %s nhưng chưa được giao %s. Phiếu đang chờ người %s của nhà máy này.', duty, place, duty); end if;
  return coalesce(not_independent(p_user, r), stopper(r), '');
end $$;

-- ---------------------------------------------------------------- Gia tri tu nap va ban chup luc nop
create function qaf.auto_value(r qaf.iqc_record, p_key text) returns text language plpgsql stable set search_path to qaf, pg_temp as $$
declare a integer; b integer;
begin
  return case p_key
    when 'object_code' then (select master_code from master_item where id = r.package_id)
    when 'object_group' then (select g.master_code || ' — ' || g.name from master_item m join master_item g on g.id = m.group_id where m.id = r.package_id)
    when 'object_ref' then (select external_code from master_item where id = r.package_id)
    when 'supplier_code' then (select master_code from master_item where id = r.supplier_org_id)
    when 'manufacturer_code' then (select master_code from master_item where id = r.manufacturer_org_id)
    when 'factory_code' then (select master_code from master_item where id = r.factory_id)
    when 'factory_ref' then (select external_code from master_item where id = r.factory_id)
    when 'std_version' then (select version_label(v.id) || ' — ' || s.name from standard_set_version v join standard_set s on s.id = v.standard_set_id where v.id = r.standard_set_version_id)
    when 'std_source' then (select source_reference from standard_set_version where id = r.standard_set_version_id)
    when 'std_validity' then (select 'từ ' || dmy(valid_from) || coalesce(' đến ' || dmy(valid_to), '') from standard_set_version where id = r.standard_set_version_id)
    when 'std_sampling' then (select nullif(concat_ws('; ', case when count(*) filter (where p.basis = 'FIXED') > 0 then format('SM01: %s chỉ tiêu', count(*) filter (where p.basis = 'FIXED')) end,
        case when count(*) filter (where p.basis = 'STANDARD') > 0 then format('SM02: %s chỉ tiêu (%s)', count(*) filter (where p.basis = 'STANDARD'),
          string_agg(distinct (s.code || ' ' || v.version_label) collate "C", ', ') filter (where p.basis = 'STANDARD')) end), '')
        from iqc_sampling_applied p left join sampling_standard_version v on v.id = p.ss_version_id left join sampling_standard s on s.id = v.sampling_standard_id where p.record_id = r.id)
    when 'record_code' then record_label(r.record_code, r.revision_no)
    when 'record_author' then (select display_name from user_profile where user_id = r.created_by)
    when 'record_created' then to_char(r.created_at at time zone 'Asia/Ho_Chi_Minh', 'DD/MM/YYYY HH24:MI:SS')
    when 'record_status' then status_name(r.status)
    when 'record_form' then (select g.form_code || ' ' || f.version_label from form_version f join form g on g.id = f.form_id where f.id = r.form_version_id)
    when 'calc_indicators' then (select count(*)::text from iqc_indicator_result where record_id = r.id)
    when 'calc_samples' then (select case when count(*) > 0 then count(*) filter (where s.state <> 'EMPTY') || '/' || count(*) end from iqc_sample_result s join iqc_indicator_result i on i.id = s.indicator_result_id where i.record_id = r.id)
    when 'calc_failed' then (select (count(*) filter (where s.judge = 'FAIL'))::text from iqc_sample_result s join iqc_indicator_result i on i.id = s.indicator_result_id where i.record_id = r.id)
    when 'calc_pass_rate' then (select case when count(*) > 0 then num(round(count(*) filter (where s.judge = 'PASS') * 100::numeric / count(*), 1)) || ' %' end from iqc_sample_result s join iqc_indicator_result i on i.id = s.indicator_result_id
        where i.record_id = r.id and s.state = 'ENTERED' and s.judge is not null)
  end;
end $$;

-- Mot gia tri da luu, viet thanh chu nhu nguoi doc.
create function qaf.value_text(p_version bigint, v jsonb) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when v is null or v in ('null', '""') then null
    when b.data_type = 'enum' then coalesce((select x ->> 'label' from jsonb_array_elements(w.options) x where x -> 'code' = v limit 1), v #>> '{}')
    when b.data_type = 'master_ref' then coalesce((select m.master_code || ' — ' || m.name from master_item m where m.master_code = v #>> '{}'), v #>> '{}')
    when b.data_type = 'date' then regexp_replace(v #>> '{}', '^([^-]*)-([^-]*)-([^-]*)$', '\3/\2/\1')
    else btrim((v #>> '{}') || ' ' || coalesce(nullif(u.attrs ->> 'symbol', ''), u.name, '')) end
  from field_version w join field_library b on b.id = w.field_id left join master_item u on u.id = w.uom_id where w.id = p_version $$;

-- {o: chu} cua moi gia tri bieu mau tu nap, doc luc nay. p_frozen: chi nhung gia tri phai giu theo phieu khi nop.
create function qaf.loaded_values(r qaf.iqc_record, f qaf.form_version, p_frozen boolean default false) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_object_agg(i.kind || '-' || i.key, case i.kind when 'auto' then auto_value(r, i.key) else value_text(i.fv, (select m.attrs -> i.key from master_item m where m.id = r.package_id)) end), '{}')
    from form_items(f) i where i.kind = 'attr' or i.kind = 'auto' and not (p_frozen and i.key like 'record\_%') $$;

create function qaf.master_copy(p_id bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', m.id, 'code', m.master_code, 'name', m.name, 'short_name', m.short_name, 'external_code', m.external_code, 'type', m.type_prefix, 'attrs', m.attrs, 'schema_version', m.schema_version_id,
    'group', case when g.id is not null then jsonb_build_object('id', g.id, 'code', g.master_code, 'name', g.name) end) from master_item m left join master_item g on g.id = m.group_id where m.id = p_id $$;

-- Danh muc nhu nguoi ky nhin thay luc nop. Sau nay sua danh muc khong lam doi phieu.
create function qaf.freeze(r qaf.iqc_record, f qaf.form_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(r.extra, '{}') || jsonb_build_object('schema', 'record_extra.v1', 'values', record_values(r.extra), 'snapshot', jsonb_build_object('at', date_trunc('second', now()),
    'master', (select coalesce(jsonb_object_agg(c.key, master_copy((j.v ->> (c.key || '_id'))::bigint)), '{}') from core_fields() c, to_jsonb(r) j(v) where c.kind = 'FK' and j.v ->> (c.key || '_id') is not null),
    'loaded', loaded_values(r, f, true),
    'links', (select coalesce(jsonb_object_agg(b.key, master_copy(m.id)), '{}') from business_fields(f) b join master_item m on m.master_code = record_values(r.extra) ->> b.key where b.data_type = 'master_ref'))) $$;

-- ---------------------------------------------------------------- Dieu kien nop
create function qaf.condition_name(p_code text) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case p_code when 'PACKAGING' then 'Điều kiện bao bì' when 'VEHICLE' then 'Phương tiện vận chuyển' when 'SHELF_LIFE' then 'Hạn sử dụng' else coalesce((select name from master_item where master_code = p_code), p_code) end $$;

-- Phieu mo lai: vi sao tieu chuan da giu khong dung duoc cho Revision nay (QD230).
create function qaf.standard_misfit(r qaf.iqc_record) returns text language plpgsql stable set search_path to qaf, pg_temp as $$
declare v standard_set_version; o iqc_record;
begin
  if r.revision_no < 2 or r.standard_set_version_id is null or r.std_state <> 'OK' then return null; end if;
  select * into v from standard_set_version where id = r.standard_set_version_id;
  if v.status <> 'APPROVED' then return format('Tiêu chuẩn %s của Revision trước đã bị thu hồi.', version_label(v.id)); end if;
  select * into o from iqc_record x where x.record_uid = r.record_uid and x.revision_no = r.revision_no - 1;
  if o.id is not null and (o.package_id, o.supplier_org_id, o.manufacturer_org_id, o.factory_id, o.inspection_date) is not distinct from (r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date) then return null; end if;
  if r.inspection_date is null or r.inspection_date < v.valid_from or r.inspection_date > v.valid_to or not exists (select 1 from standard_scope s where s.version_id = v.id and s.object_id = r.package_id
      and (s.supplier_org_id is null or s.supplier_org_id = r.supplier_org_id) and (s.manufacturer_org_id is null or s.manufacturer_org_id = r.manufacturer_org_id) and (s.factory_id is null or s.factory_id = r.factory_id)) then
    return format('Tiêu chuẩn %s không áp dụng cho đối tượng, nhà cung cấp, nhà sản xuất, nhà máy hoặc ngày kiểm tra đang khai báo.', version_label(v.id));
  end if;
  return null;
end $$;

-- Ghi chu nguon cua bang AQL dung den ke hoach cua phieu. p_whole: ke ca ghi chu cho ca bo bang.
create function qaf.plan_marks(p_record bigint, p_whole boolean) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select x.text from (select case when m.letter is null then m.note else format('Mã %s × AQL %s: bảng hiển thị ghi %s, sheet tra ghi %s, bộ này đang dùng %s. %s', m.letter, num(m.aql), coalesce(nullif(m.shown_text, ''), '?'), coalesce(nullif(m.lookup_text, ''), '?'), coalesce(nullif(m.used_text, ''), '?'), m.note) end as text, min(m.id) as first
    from iqc_sampling_applied a join standard_line l on l.id = a.standard_line_id and l.sampling_method = 'SM02' join sampling_source_mark m on m.ss_version_id = l.sampling_standard_version_id
   where a.record_id = p_record and a.ss_version_id is not null and case when m.letter is null then p_whole else m.aql = l.aql and m.letter in (
     with recursive walk(id, path) as (select c.id, array[c.id] from sampling_code_letter c where c.ss_version_id = l.sampling_standard_version_id and c.letter = l.code_letter
       union all select c.use_letter_id, w.path || c.use_letter_id from walk w join sampling_aql_cell c on c.code_letter_id = w.id and c.aql = l.aql where c.use_letter_id is not null and c.use_letter_id <> all(w.path))
     select s.letter from walk w join sampling_code_letter s on s.id = w.id) end group by 1) x order by x.first) $$;

create function qaf.conclusion_problems(r qaf.iqc_record) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare d jsonb; o text := overall(r.id); c text; n text; q text; v numeric; p text[] := '{}';
begin
  select draft into d from iqc_conclusion where record_id = r.id;
  c := coalesce(d ->> 'final', '');
  if o = 'INCOMPLETE' then return array['Đánh giá tổng hợp: chưa đủ dữ liệu nên chưa kết luận được.']; end if;
  if c = '' then return array['Chưa chọn kết luận chất lượng.']; end if;
  n := conclusion_name(c);
  if c <> all(allowed(o)) then return array[format('Đánh giá tổng hợp là %s nên không chọn được kết luận %s.', overall_name(o), n)]; end if;
  if d ->> 'basis' is distinct from basis(r.id) then return array['Dữ liệu đã thay đổi sau khi chọn kết luận. Hãy xem lại kết quả rồi bấm “Xác nhận lại kết luận”.']; end if;
  q := strip(d ->> 'accepted_qty');
  if c = 'PARTIAL' and q is not null and (q !~ '^-?[0-9]+([.,][0-9]{1,4})?$' or length(q) > 30 or replace(q, ',', '.')::numeric >= 1e13) then return array['Số lượng được chấp nhận: chỉ nhận số, tối đa 4 chữ số thập phân.']; end if;
  if c <> 'ACCEPT' and strip(d ->> 'reason') is null then p := p || (n || ': bắt buộc ghi lý do.'); end if;
  if c = 'CONDITIONAL' and strip(d ->> 'acceptance_conditions') is null then p := p || (n || ': bắt buộc ghi điều kiện chấp nhận.'); end if;
  if c = 'PARTIAL' then
    v := replace(q, ',', '.')::numeric;
    if strip(d ->> 'partial_scope') is null then p := p || (n || ': bắt buộc ghi phạm vi được chấp nhận.'); end if;
    if strip(d ->> 'use_conditions') is null then p := p || (n || ': bắt buộc ghi điều kiện xử lý.'); end if;
    if r.received_qty is null then p := p || (n || ': thiếu tổng số lượng (số lượng nhận).');
    elsif v is null then p := p || (n || ': bắt buộc nhập số lượng được chấp nhận.');
    elsif v <= 0 or v >= r.received_qty then p := p || format('%s: số lượng được chấp nhận phải lớn hơn 0 và nhỏ hơn tổng (%s).', n, num(r.received_qty)); end if;
  end if;
  return p;
end $$;

-- Moi thu phai du truoc khi nop. Rong: nop duoc.
create function qaf.submit_problems(r qaf.iqc_record, f qaf.form_version) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare p text[] := '{}'; names jsonb := form_labels(f); by_lot boolean := r.lot_schema is not null; j jsonb := to_jsonb(r); k text; x record; v standard_set_version; mis text; vals jsonb := record_values(r.extra); need text;
begin
  select * into v from standard_set_version where id = r.standard_set_version_id;
  foreach k in array array['factory', 'package', 'supplier_org'] || case when by_lot then '{}' else array['qty_uom'] end loop
    if j ->> (k || '_id') is null then p := p || format('Thiếu %s.', names ->> k); end if;
  end loop;
  foreach k in array array['received_date', 'inspection_date'] || case when by_lot then '{}' else array['received_qty', 'lot_no'] end loop
    if coalesce(j ->> k, '') = '' then p := p || format('Thiếu %s.', names ->> k); end if;
  end loop;
  if by_lot then
    if not exists (select 1 from iqc_record_lot where record_id = r.id) then
      p := p || case when v.nsx_rule is distinct from 'NOT_APPLICABLE' then 'Chưa khai báo lô: hãy nhập ngày sản xuất và số lượng.' else 'Chưa khai báo lô: hãy nhập số lượng.' end;
    end if;
    p := p || array(select t.text from iqc_record_lot l cross join lateral (values
        (1, case when v.nsx_rule is distinct from 'NOT_APPLICABLE' and l.production_date is null then 'thiếu ngày sản xuất' end), (2, case when v.mfr_lot_rule = 'REQUIRED' and l.manufacturer_lot is null then 'thiếu số lô nhà sản xuất (tiêu chuẩn áp dụng yêu cầu)' end),
        (3, case when l.lot_qty is null then 'thiếu số lượng' when l.qty_uom_id is null then 'số lượng chưa có đơn vị' end)) y(n, what) cross join lateral (select format('Dòng lô %s: %s.', l.line_no, y.what)) t(text)
      where l.record_id = r.id and y.what is not null order by l.line_no, y.n) || lots_mixed(r, f);
  end if;
  if is_real() then
    p := p || array(select format('%s %s: quan hệ với %s chưa được xác nhận trong Master Data. Chỉ dùng cho nháp và thử nghiệm FAKE.', names ->> y.k, o.name, m.name)
           from (values (1, 'supplier_org', 'SUPPLIER', r.supplier_org_id), (2, 'manufacturer_org', 'MANUFACTURER', r.manufacturer_org_id)) y(n, k, side, id) join master_item o on o.id = y.id join master_item m on m.id = r.package_id
          where linked(r.package_id, y.side) is null order by y.n)
        || array(select 'Bảng AQL chưa được xác minh với nguồn chính thức: ' || m from unnest(plan_marks(r.id, true)) m);
  end if;
  p := p || array(select format('Thiếu %s.', coalesce(i.label, c.label)) from form_items(f) i join core_fields() c on c.key = i.key where i.kind = 'field' and i.required and not (by_lot and i.key in ('production_date', 'lot_no'))
         and i.key not in ('factory', 'package', 'received_date', 'inspection_date', 'received_qty', 'qty_uom', 'supplier_org', 'lot_no') and coalesce(j ->> (i.key || case when c.kind = 'FK' then '_id' else '' end), '') = '' order by i.pos)
    || array(select format('Thiếu %s.', b.label) from business_fields(f) b where b.required and not b.retired and coalesce(vals -> b.key, 'null') = 'null' order by b.pos)
    || array(select format('%s: giá trị không hợp lệ.', b.label) from business_fields(f) b cross join lateral clean_value(b.data_type, b.widget, b.decimals, b.options, b.rules, b.master_type, vals ->> b.key) z
              where not b.retired and coalesce(vals -> b.key, 'null') <> 'null' and z.error is not null and not keeps_meaning(b.data_type, b.options, b.master_type, vals -> b.key) order by b.pos);
  if r.std_state = 'MISSING' then p := p || 'Chưa có tiêu chuẩn phù hợp cho lô này.'::text; elsif r.std_state = 'CONFLICT' then p := p || 'Có nhiều tiêu chuẩn cùng khớp lô này; hệ thống không tự chọn.'::text;
  elsif not exists (select 1 from iqc_indicator_result where record_id = r.id) then p := p || 'Phiếu chưa có chỉ tiêu nào để kiểm tra.'::text; end if;
  mis := standard_misfit(r);
  if mis is not null then p := p || (mis || ' Cần người có quyền mở lại phiếu thực hiện “Đổi tiêu chuẩn”, sau đó kiểm tra lại kết quả.');
  elsif r.std_state = 'OK' and v.status <> 'APPROVED' then
    p := p || format('Tiêu chuẩn %s đã bị thu hồi. Hãy bấm Lưu để hệ thống chọn lại tiêu chuẩn, sau đó xem lại kết quả và kết luận.', version_label(v.id));
  end if;
  p := p || array(select 'Chưa chọn kết quả cho: ' || condition_name(c.condition_code) from iqc_condition_result c where c.record_id = r.id and c.result = 'INCOMPLETE' order by c.condition_code collate "C")
    || array(select format('%s: còn %s ô mẫu chưa nhập (ô trống không được coi là đạt).', m.name, count(*)) from iqc_indicator_result i join master_item m on m.id = i.indicator_id join iqc_sample_result s on s.indicator_result_id = i.id
              where i.record_id = r.id and s.state = 'EMPTY' group by i.id, m.name order by i.display_order, i.id);
  select string_agg(distinct m.name collate "C", ', ') into need from iqc_sampling_applied a join master_item m on m.id = a.sample_uom_id where a.record_id = r.id and a.unit_state = 'NEED_UNITS';
  if need is not null then p := p || format('Thiếu số đơn vị lấy mẫu có trong lô (%s): số lượng lô tính theo đơn vị khác, hệ thống không tự quy đổi.', need); end if;
  p := p || array(select format('%s: kế hoạch cần %s mẫu nhưng lô có ít hơn. Hệ thống không giảm số mẫu, không đổi Ac/Re và không kết luận; cần xử lý theo quy định được phê duyệt (ví dụ dùng tiêu chuẩn đã phát hành có mã cỡ mẫu phù hợp).', m.name, a.sample_n)
         from iqc_sampling_applied a join master_item m on m.id = a.indicator_id left join iqc_indicator_result i on i.record_id = a.record_id and i.indicator_id = a.indicator_id where a.record_id = r.id and a.lot_short order by i.display_order, a.indicator_id);
  if cardinality(p) = 0 or overall(r.id) <> 'INCOMPLETE' then p := p || conclusion_problems(r); end if;
  return p;
end $$;

-- ---------------------------------------------------------------- Cac buoc
create function qaf.conclusion_words(p_record bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce((select jsonb_strip_nulls(jsonb_build_object('conclusion', conclusion_name(c.final), 'conclusion_reason', c.reason, 'acceptance_conditions', c.acceptance_conditions, 'accepted_qty', num(c.accepted_qty), 'remaining_qty', num(c.rejected_qty),
    'partial_scope', c.partial_scope, 'use_conditions', c.use_conditions)) from iqc_conclusion c where c.record_id = p_record and c.final is not null), '{}') $$;

create function qaf.confirm_step(p_record bigint, p_user integer, p_level integer, p_role text, p_action text, p_comment text) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  insert into record_confirmation (record_id, round_no, level, user_id, full_name, role_code, action, comment, record_version_sha256, confirmed_at)
  select r.id, r.confirm_round, p_level, p_user, p.display_name, p_role, p_action, strip(p_comment), sha(snapshot(r.id)), clock_timestamp() from iqc_record r, user_profile p where r.id = p_record and p.user_id = p_user;
exception when integrity_constraint_violation then
  perform refuse(format('Không thể xác nhận cấp %s (người xác nhận trùng hoặc sai thứ tự).', p_level));
end $$;

create function qaf.set_status(p_record bigint, p_user integer, p_new text, p_reason text, p_was jsonb default '{}', p_now jsonb default '{}', p_round integer default 0) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare r iqc_record;
begin
  perform close_draft(p_record);                                               -- nhung gi da go truoc buoc nay thuoc trang thai cu
  select * into r from iqc_record where id = p_record;
  update iqc_record x set status = p_new, confirm_round = x.confirm_round + p_round, updated_by = p_user, updated_at = clock_timestamp(), row_version = x.row_version + 1 where x.id = p_record;
  insert into record_status_history (record_id, from_status, to_status, by_user, reason, at) values (p_record, r.status, p_new, p_user, p_reason, clock_timestamp());
  perform audit(p_user, 'STATUS', 'iqc_record', record_label(r.record_code, r.revision_no), jsonb_build_object('status', r.status) || p_was, jsonb_build_object('status', p_new, 'reason', p_reason) || p_now);
end $$;

-- p_step: SUBMIT, CHECK, RETURN, APPROVE, CANCEL, REOPEN. p {comment, reason, seen}. seen: row_version cua trang ma nguoi ky da xem.
create function public.qaf_record_step(p_id bigint, p_step text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  u integer := uid(); r iqc_record; f form_version; c iqc_conclusion; n iqc_record; q record; perm text; duty text; v_reason text := strip(p ->> 'reason'); v_comment text := strip(p ->> 'comment'); stop text; was jsonb; before jsonb; samples jsonb; conds jsonb; units jsonb; partial boolean;
begin
  if p_step = 'RETURN' and v_reason is null then perform refuse('Trả lại hồ sơ: bắt buộc ghi lý do.'); end if;
  if p_step = 'CANCEL' and v_reason is null then perform refuse('Hủy hồ sơ: bắt buộc ghi lý do.'); end if;
  if p_step = 'REOPEN' and v_reason is null then perform refuse('Mở lại hồ sơ: bắt buộc ghi lý do.'); end if;
  r := lock_record(p_id);
  select * into f from form_version where id = r.form_version_id;

  if p_step in ('CHECK', 'RETURN', 'APPROVE') then
    if p_step = 'CHECK' and r.status <> 'SUBMITTED' then perform refuse('Chỉ hồ sơ Đã nộp mới được giám sát.', 'STALE'); end if;
    if p_step = 'RETURN' and r.status not in ('SUBMITTED', 'CHECKED') then perform refuse('Chỉ hồ sơ Đã nộp hoặc Đã giám sát mới được trả lại.', 'STALE'); end if;
    if p_step = 'APPROVE' and r.status <> 'CHECKED' then perform refuse('Chỉ hồ sơ Đã giám sát mới được phê duyệt.', 'STALE'); end if;
    -- Ai do da tra lai va nop lai trong luc do: khong ky vao du lieu chua ai xem.
    if strip(p ->> 'seen') <> r.row_version::text then perform refuse(format('Phiếu đã thay đổi từ lúc bạn mở trang (hiện là %s). Hãy xem lại phiếu rồi xác nhận.', status_name(r.status)), 'STALE'); end if;
    perm := case r.status when 'SUBMITTED' then 'iqc.check_record' else 'iqc.approve_record' end; duty := case r.status when 'SUBMITTED' then 'giám sát' else 'phê duyệt' end;
    if not may(u, perm, r.factory_id) or not_independent(u, r) is not null then perform refuse(coalesce(nullif(why_not(u, r), ''), format('Bạn không có quyền %s.', duty)), 'NOT_ALLOWED'); end if;
    stop := case when p_step <> 'RETURN' then stopper(r) end;
    if stop is not null then perform refuse(stop); end if;
  end if;

  if p_step = 'SUBMIT' then
    if not editable(r.status) then perform refuse('Chỉ hồ sơ Nháp / Bị trả lại / Mở lại mới được nộp.', 'STALE'); end if;
    if not can_edit(u, r) or not may(u, 'iqc.submit_record', r.factory_id) then perform refuse(coalesce(nullif(why_not(u, r), ''), 'Bạn không có quyền nộp hồ sơ này.'), 'NOT_ALLOWED'); end if;
    if strip(p ->> 'seen') <> r.row_version::text then perform refuse('Hồ sơ đã được thay đổi ở nơi khác sau khi bạn mở. Hãy tải lại trang (dữ liệu đã lưu không bị mất).', 'STALE'); end if;
    perform refuse_all(submit_problems(r, f));
    update iqc_record x set extra = freeze(r, f) where x.id = p_id;
    select * into c from iqc_conclusion where record_id = p_id;
    partial := c.draft ->> 'final' = 'PARTIAL';
    update iqc_conclusion x set final = c.draft ->> 'final', reason = nullif(c.draft ->> 'reason', ''), acceptance_conditions = case when c.draft ->> 'final' = 'CONDITIONAL' then c.draft ->> 'acceptance_conditions' end,
      lot_total_qty = case when partial then r.received_qty end, accepted_qty = case when partial then replace(c.draft ->> 'accepted_qty', ',', '.')::numeric end, rejected_qty = case when partial then r.received_qty - replace(c.draft ->> 'accepted_qty', ',', '.')::numeric end,
      partial_scope = case when partial then c.draft ->> 'partial_scope' end, use_conditions = case when partial then c.draft ->> 'use_conditions' end,
      chosen_by = coalesce((c.draft ->> 'by')::integer, u), chosen_at = coalesce((c.draft ->> 'at')::timestamptz, now()), basis_sha256 = c.draft ->> 'basis', draft = null, confirmed_by = null where x.record_id = p_id;
    perform confirm_step(p_id, u, 1, 'QAF_INSPECTOR', 'SUBMIT', v_comment);
    perform set_status(p_id, u, 'SUBMITTED', v_comment, '{}', conclusion_words(p_id));

  elsif p_step = 'CHECK' then
    perform confirm_step(p_id, u, 2, 'QAF_SUPERVISOR', 'CHECK', v_comment);
    perform set_status(p_id, u, 'CHECKED', v_comment);

  elsif p_step = 'RETURN' then
    was := conclusion_words(p_id);
    perform set_status(p_id, u, 'RETURNED', v_reason, was, '{}', 1);
    -- Nguoi nhap thay lai ket luan nhu luc nop, giu hoac doi.
    update iqc_conclusion x set draft = jsonb_build_object('final', x.final, 'reason', coalesce(x.reason, ''), 'acceptance_conditions', coalesce(x.acceptance_conditions, ''), 'accepted_qty', coalesce(num(x.accepted_qty), ''), 'partial_scope', coalesce(x.partial_scope, ''),
        'use_conditions', coalesce(x.use_conditions, ''), 'basis', x.basis_sha256, 'by', x.chosen_by, 'at', x.chosen_at),
      final = null, reason = null, acceptance_conditions = null, lot_total_qty = null, accepted_qty = null, rejected_qty = null, partial_scope = null, use_conditions = null, chosen_by = null, chosen_at = null, basis_sha256 = null
     where x.record_id = p_id and x.final is not null and x.chosen_by is not null;

  elsif p_step = 'APPROVE' then
    if r.std_state <> 'OK' or r.standard_set_version_id is null then perform refuse('Không thể phê duyệt chính thức: thiếu hoặc xung đột bộ tiêu chuẩn áp dụng (ER-07).'); end if;
    perform refuse_all(lots_mixed(r, f));
    update iqc_conclusion set confirmed_by = u where record_id = p_id;
    perform confirm_step(p_id, u, 3, 'QAF_APPROVER', 'APPROVE', v_comment);
    if r.revision_no > 1 then                                                  -- ban da duyet truoc do thanh Da thay the; moi phieu chi co mot ban da duyet
      select * into n from iqc_record x where x.record_uid = r.record_uid and x.status = 'APPROVED' for update;
      if n.id is not null then
        update iqc_record x set status = 'SUPERSEDED', updated_by = u, updated_at = clock_timestamp(), row_version = x.row_version + 1 where x.id = n.id;
        insert into record_status_history (record_id, from_status, to_status, by_user, reason, at) values (n.id, 'APPROVED', 'SUPERSEDED', u, 'Thay thế bởi ' || record_label(r.record_code, r.revision_no), clock_timestamp());
        perform audit(u, 'STATUS', 'iqc_record', record_label(n.record_code, n.revision_no), '{"status": "APPROVED"}', jsonb_build_object('status', 'SUPERSEDED', 'by', record_label(r.record_code, r.revision_no)));
      end if;
    end if;
    perform set_status(p_id, u, 'APPROVED', v_comment, '{}', conclusion_words(p_id));

  elsif p_step = 'CANCEL' then
    if not is_open(r.status) then perform refuse('Chỉ hồ sơ chưa phê duyệt mới được hủy.', 'STALE'); end if;
    if not (r.created_by = u and may(u, 'iqc.cancel_record', r.factory_id) or may(u, 'iqc.reopen_record', r.factory_id)) then
      perform refuse('Chỉ người lập hồ sơ (hoặc quản lý QA) được giao nhà máy của phiếu mới được hủy.', 'NOT_ALLOWED');
    end if;
    perform set_status(p_id, u, 'CANCELLED', v_reason);

  elsif p_step = 'REOPEN' then
    -- Revision moi giu phien ban bieu mau, tieu chuan va ke hoach lay mau cua ban da duyet (DEC-252).
    if r.status <> 'APPROVED' then perform refuse('Chỉ hồ sơ Đã phê duyệt mới được mở lại.', 'STALE'); end if;
    if not may(u, 'iqc.reopen_record', r.factory_id) then perform refuse('Bạn không có quyền mở lại hồ sơ của nhà máy này (quyền cấp riêng, theo từng nhà máy).', 'NOT_ALLOWED'); end if;
    if exists (select 1 from iqc_record x where x.record_uid = r.record_uid and is_open(x.status)) then perform refuse('Hồ sơ này đã có một Revision đang xử lý.', 'STALE'); end if;
    before := snapshot(p_id);
    insert into iqc_record (record_uid, revision_no, record_code, form_version_id, status, reopen_reason, created_by, updated_by, confirm_round, lot_schema, standard_set_version_id, std_state, factory_id, received_date, received_time, package_id, received_qty, qty_uom_id,
      supplier_org_id, manufacturer_org_id, inspection_date, production_date, coa_no, coa_issue_date, lot_no, container_no, lid_manufacturer_org_id, lid_supplier_org_id, lid_lot_no, note, extra)
    values (r.record_uid, r.revision_no + 1, r.record_code, r.form_version_id, 'REOPENED', v_reason, u, u, 1, r.lot_schema, r.standard_set_version_id, r.std_state, r.factory_id, r.received_date, r.received_time, r.package_id, r.received_qty, r.qty_uom_id,
      r.supplier_org_id, r.manufacturer_org_id, r.inspection_date, r.production_date, r.coa_no, r.coa_issue_date, r.lot_no, r.container_no, r.lid_manufacturer_org_id, r.lid_supplier_org_id, r.lid_lot_no, r.note, with_values(null, record_values(r.extra))) returning * into n;
    insert into iqc_record_lot (record_id, lot_uid, line_no, production_date, auto_lot, manufacturer_lot, lot_qty, expiry_date, qty_uom_id)
    select n.id, lot_uid, line_no, production_date, auto_lot, manufacturer_lot, lot_qty, expiry_date, qty_uom_id from iqc_record_lot where record_id = p_id order by line_no;
    select jsonb_object_agg(i.indicator_id, x.cells) into samples from iqc_indicator_result i cross join lateral (select jsonb_object_agg(s.sample_no, case s.state when 'NA' then 'N/A' else coalesce(num(s.value_num), s.value_pf) end) as cells
        from iqc_sample_result s where s.indicator_result_id = i.id and s.state <> 'EMPTY') x where i.record_id = p_id and x.cells is not null;
    select jsonb_object_agg(condition_code, result) into conds from iqc_condition_result where record_id = p_id;
    select jsonb_object_agg(coalesce(sample_uom_id, 0), available_qty) into units from (select distinct on (coalesce(sample_uom_id, 0)) sample_uom_id, available_qty from iqc_sampling_applied where record_id = p_id and available_qty is not null) y;
    perform rebuild(n.id, null, coalesce(samples, '{}'), coalesce(conds, '{}'), coalesce(units, '{}'), true);
    insert into record_status_history (record_id, from_status, to_status, by_user, reason, at) values (n.id, null, 'REOPENED', u, v_reason, clock_timestamp());
    select jsonb_object_agg(d.key, d.value) into was from jsonb_each(diff(before, snapshot(n.id))) d where d.key ~ '^(form_version|standard|rule_version|std_state)';
    perform audit(u, 'REOPEN', 'iqc_record', record_label(n.record_code, n.revision_no), jsonb_build_object('from', record_label(r.record_code, r.revision_no)), jsonb_build_object('reason', v_reason, 'diff_vs_previous', coalesce(was, '{}')));
    return record_answer(n.id);
  else
    perform refuse('Thao tác không hợp lệ.', 'BAD_STEP');
  end if;
  return record_answer(p_id);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
revoke all on function public.qaf_record_create(jsonb), public.qaf_record_save(bigint, jsonb), public.qaf_record_step(bigint, text, jsonb) from public, anon;
grant execute on function public.qaf_record_create(jsonb), public.qaf_record_save(bigint, jsonb), public.qaf_record_step(bigint, text, jsonb) to authenticated;
