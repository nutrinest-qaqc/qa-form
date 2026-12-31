-- D3-07: du lieu de in PDF va xuat Excel mot phieu. Tep do trinh duyet tao, khong luu o may chu; moi lan xuat ghi mot dong nhat ky.
-- Mot gia tri co kieu: ["t", chu] | ["d", ngay] | ["n", so, don vi] | ["w", tai khoan, luc]. Trong: ["t", ""].

create function qaf.x_date(d date) returns jsonb language sql immutable set search_path to '' as $$ select case when d is null then '["t", ""]'::jsonb else jsonb_build_array('d', d) end $$;
create function qaf.x_text(t text) returns jsonb language sql immutable set search_path to '' as $$ select jsonb_build_array('t', coalesce(t, '')) $$;
create function qaf.x_qty(v numeric, p_unit text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$ select case when v is null then x_text(p_unit) else jsonb_build_array('n', num(v), coalesce(btrim(p_unit), '')) end $$;

-- Ma va ten danh muc; ten nhu luc nop neu phieu da nop.
create function qaf.x_master(r qaf.iqc_record, p_key text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select x_text((select m.master_code || ' ' || case when s.v ->> 'id' = m.id::text then s.v ->> 'name' else m.name end from master_item m, (select case when not editable(r.status) then r.extra -> 'snapshot' -> 'master' -> p_key end) s(v)
    where m.id = (to_jsonb(r) ->> (p_key || '_id'))::bigint)) $$;

-- Phan dau cua phieu: [[nhan, gia tri], ...]. Bieu mau doi dau (form_layout.v1) giu dung cac dong ma tep cua no van co.
create function qaf.x_head(u integer, r qaf.iqc_record, f qaf.form_version) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare a iqc_record := r; body jsonb; std text; lots_ boolean := r.lot_schema is not null; v_unit text := (select attrs ->> 'symbol' from master_item where id = r.qty_uom_id);
begin
  std := coalesce((select format('%s (%s)', version_label(v.id), v.source_reference) from standard_set_version v where v.id = r.standard_set_version_id), 'THIẾU / XUNG ĐỘT');
  if f.layout ->> 'schema' = 'form_layout.v2' then
    a.lot_schema := null;                         -- lay ca so luong va don vi, tren man hinh chung nam o phan lo
    select jsonb_agg(jsonb_build_array((c.v ->> 'label') || case when coalesce(c.v ->> 'unit', '') <> '' then format(' (%s)', c.v ->> 'unit') else '' end,
        case when coalesce(c.v ->> 'value', '') <> '' and c.v ->> 'type' = 'date' then x_date((c.v ->> 'value')::date) when coalesce(c.v ->> 'value', '') <> '' and c.v ->> 'type' in ('int', 'decimal') then x_qty((c.v ->> 'value')::numeric, '') else x_text(c.v ->> 'text') end) order by g.n, c.n)
      into body from jsonb_array_elements(page_groups(u, a, f, false)) with ordinality g(v, n) cross join lateral jsonb_array_elements(g.v -> 'cells') with ordinality c(v, n)
      where not (lots_ and c.v ->> 'kind' = 'field' and c.v ->> 'key' in ('production_date', 'lot_no'));
  else
    body := jsonb_build_array(jsonb_build_array('Nhà máy', x_master(r, 'factory')), jsonb_build_array('Ngày nhận', x_date(r.received_date)), jsonb_build_array('Thời gian', x_text(to_char(r.received_time, 'HH24:MI'))),
        jsonb_build_array('Nguyên vật liệu (bao bì)', x_master(r, 'package')), jsonb_build_array('Số lượng', x_qty(r.received_qty, v_unit)), jsonb_build_array('Nhà cung cấp', x_master(r, 'supplier_org')),
        jsonb_build_array('Nhà sản xuất', x_master(r, 'manufacturer_org')), jsonb_build_array('Ngày kiểm tra', x_date(r.inspection_date)))
      || case when lots_ then '[]' else jsonb_build_array(jsonb_build_array('Ngày sản xuất', x_date(r.production_date))) end
      || jsonb_build_array(jsonb_build_array('COA số', x_text(r.coa_no)), jsonb_build_array('Ngày phát hành COA', x_date(r.coa_issue_date)))
      || case when lots_ then '[]' else jsonb_build_array(jsonb_build_array('Lô/lot/batch', x_text(r.lot_no))) end
      || jsonb_build_array(jsonb_build_array('Số Cont', x_text(r.container_no)), jsonb_build_array('Nắp — nhà sản xuất', x_master(r, 'lid_manufacturer_org')), jsonb_build_array('Nắp — nhà cung cấp', x_master(r, 'lid_supplier_org')),
        jsonb_build_array('Nắp — lô/lot', x_text(r.lid_lot_no)));
  end if;
  return jsonb_build_array(jsonb_build_array('Mã phiếu / Revision', x_text(record_label(r.record_code, r.revision_no))), jsonb_build_array('Biểu mẫu / phiên bản', x_text((select form_code from form where id = f.form_id) || ' ' || f.version_label)),
      jsonb_build_array('Trạng thái', x_text(status_name(r.status)))) || coalesce(body, '[]')
    || jsonb_build_array(jsonb_build_array('Bộ tiêu chuẩn áp dụng', x_text(std)), jsonb_build_array('Phiên bản quy tắc tính', x_text(r.rule_version)),
      jsonb_build_array('Lập bởi / lúc', jsonb_build_array('w', (select username from auth_user where id = r.created_by), r.created_at)), jsonb_build_array('Ghi chú', x_text(r.note)));
end $$;

create function qaf.x_plan(a qaf.iqc_sampling_applied) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when a.record_id is null or a.sample_n = 0 then 'Chưa có kế hoạch'
    when a.accept_rule is not null then plan_words(row(a.ss_version_id, a.code_letter, a.sample_n, a.aql, a.ac, a.re, a.basis, a.chosen_letter, a.accept_rule, null)::sampling_plan)
      || case when a.basis = 'FIXED' then ' · số mẫu cố định' else coalesce((select format(' · %s %s', s.code, v.version_label) from sampling_standard_version v join sampling_standard s on s.id = v.sampling_standard_id where v.id = a.ss_version_id), '') end
    when a.basis = 'FIXED' then format('%s mẫu (cố định) · Ac %s / Re %s', a.sample_n, coalesce(a.ac::text, '?'), coalesce(a.re::text, '?'))
    else format('Mã %s · %s mẫu · AQL %s · Ac %s / Re %s', coalesce(a.code_letter, '—'), a.sample_n, coalesce(num(a.aql), '—'), coalesce(a.ac::text, '?'), coalesce(a.re::text, '?')) end $$;

create function public.qaf_record_export(p_id bigint, p_format text) returns jsonb language plpgsql volatile security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); r iqc_record; f form_version; c iqc_conclusion; o jsonb;
begin
  if p_format is null or p_format not in ('xlsx', 'pdf') then perform refuse('Chỉ xuất được Excel hoặc PDF.'); end if;
  select * into r from iqc_record where id = p_id;
  if r.id is null then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  if r.data_use <> data_use_now() and not (data_use_now() = 'OFFICIAL' and r.data_use = 'UAT' and has_perm(u, 'iqc.view_uat_records')) then perform refuse('Bạn không có quyền xem phiếu này.', 'NOT_ALLOWED'); end if;
  select * into f from form_version where id = r.form_version_id; select * into c from iqc_conclusion where record_id = r.id;
  o := jsonb_build_object('format', p_format, 'data_use', r.data_use, 'code', r.record_code, 'rev', r.revision_no, 'label', record_label(r.record_code, r.revision_no), 'at', clock_timestamp(),
    'form', (select jsonb_build_object('code', g.form_code, 'title', coalesce(nullif(f.layout -> 'info' ->> 'title', ''), g.title)) from form g where g.id = f.form_id), 'head', x_head(u, r, f),
    'lots', case when r.lot_schema is not null then jsonb_build_object('total', lot_totals(r.id), 'rows', (select coalesce(jsonb_agg(jsonb_build_array(l.line_no, l.production_date, l.auto_lot, l.manufacturer_lot, num(l.lot_qty), m.attrs ->> 'symbol', l.expiry_date) order by l.line_no), '[]')
        from iqc_record_lot l left join master_item m on m.id = l.qty_uom_id where l.record_id = r.id)) end,
    'indicators', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'numeric', coalesce(l.result_type = 'NUMERIC', false), 'unit', coalesce(un.attrs ->> 'symbol', ''), 'standard', case when l.id is not null then limits_text(l) end, 'plan', x_plan(a), 'defects', i.defect_count, 'result', i.result,
        'cells', (select coalesce(jsonb_agg(jsonb_build_array(x.sample_no, x.state, num(x.value_num), x.value_pf) order by x.sample_no), '[]') from iqc_sample_result x where x.indicator_result_id = i.id)) order by i.display_order, i.id), '[]')
        from iqc_indicator_result i join master_item m on m.id = i.indicator_id left join iqc_sampling_applied a on a.record_id = r.id and a.indicator_id = i.indicator_id left join standard_line l on l.id = a.standard_line_id left join master_item un on un.id = l.uom_id where i.record_id = r.id),
    'conditions', (select coalesce(jsonb_agg(jsonb_build_array(coalesce(m.name, k.label), coalesce(t.result, 'INCOMPLETE')) order by k.pos), '[]') from conditions_of(r.id, f.layout, r.standard_set_version_id) k left join master_item m on m.id = k.par_id left join iqc_condition_result t on t.record_id = r.id and t.condition_code = k.code),
    'conclusion', jsonb_build_object('suggested', c.suggested, 'note', c.suggested_note, 'final', c.final, 'reason', c.reason, 'conditions', c.acceptance_conditions, 'total', num(c.lot_total_qty), 'accepted', num(c.accepted_qty), 'rejected', num(c.rejected_qty), 'scope', c.partial_scope, 'use', c.use_conditions,
        'by', (select coalesce(p.display_name, a.username) from auth_user a left join user_profile p on p.user_id = a.id where a.id = c.chosen_by), 'at', c.chosen_at),
    'confirms', (select coalesce(jsonb_agg(jsonb_build_object('level', k.level, 'user', a.username, 'name', k.full_name, 'role', k.role_code, 'at', k.confirmed_at, 'action', k.action, 'comment', coalesce(k.comment, ''), 'sha', left(k.record_version_sha256, 16)) order by k.round_no, k.level), '[]')
        from record_confirmation k join auth_user a on a.id = k.user_id where k.record_id = r.id));
  perform audit(u, 'EXPORT', 'iqc_record', record_label(r.record_code, r.revision_no), null, jsonb_build_object('format', 'export ' || p_format));
  return o;
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
revoke all on function public.qaf_record_export(bigint, text) from public, anon; grant execute on function public.qaf_record_export(bigint, text) to authenticated;
