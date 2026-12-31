-- D2 phan 5a: doc trang phieu, danh sach, cong viec cua toi, lich su; doi tieu chuan cua phieu mo lai.

-- ---------------------------------------------------------------- Tim chu Viet
-- fold: khong phan biet hoa thuong, giu dau (ma, so lo). plain: bo ca dau, D = Đ (ten).
create function qaf.fold(v text) returns text language sql immutable set search_path to '' as $$ select lower(v collate "und-x-icu") $$;
create function qaf.plain(v text) returns text language sql immutable set search_path to '' as $$
  select lower(regexp_replace(translate(regexp_replace(normalize(v, NFD), '[\u0300-\u036f]', '', 'g'), 'Đđ', 'Dd'), '\s+', ' ', 'g') collate "und-x-icu") $$;
create function qaf.has(p_text text, p_find text) returns boolean language sql immutable set search_path to qaf, pg_temp as $$ select position(fold(p_find) in fold(p_text)) > 0 $$;
create function qaf.has_plain(p_text text, p_find text) returns boolean language sql immutable set search_path to qaf, pg_temp as $$ select position(btrim(plain(p_find)) in plain(p_text)) > 0 $$;

create function qaf.data_use_now() returns text language sql stable set search_path to qaf, pg_temp as $$ select case stage when 'LIVE' then 'OFFICIAL' else stage end from qaf_environment $$;
create function qaf.result_name(s text) returns text language sql immutable set search_path to '' as $$
  select case s when 'PASS' then 'Đạt' when 'FAIL' then 'Không đạt' when 'NA' then 'N/A' when 'INCOMPLETE' then 'Chưa đủ' when 'NO_STANDARD' then 'Thiếu tiêu chuẩn' else s end $$;

-- Gioi han bang chu, dung nhu tren LOCAL: so le co dinh neu tieu chuan khai bao, va noi ro khi lam tron che mat chu so.
create function qaf.shown(v numeric, d integer) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select case when v is null then '?' when d is null then num(v) when round(v, d) = v then round(v, d)::text else round(v, d)::text || ' (chính xác ' || num(v) || ')' end $$;
create function qaf.limits_text(l qaf.standard_line) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case
    when l.condition_type in ('RANGE_NOMINAL', 'RANGE_MINMAX') and l.lower_inclusive is not null then
      case when l.condition_type = 'RANGE_NOMINAL' and (l.nominal is null or l.tol_minus is null or l.tol_plus is null) then '—' else
        case when l.condition_type = 'RANGE_NOMINAL' then format('%s (−%s / +%s): ', shown(l.nominal, d), shown(l.tol_minus, d), shown(l.tol_plus, d)) else '' end
        || format('%s %s và %s %s', case when lo then '≥' else '>' end, shown(case l.condition_type when 'RANGE_NOMINAL' then l.nominal - l.tol_minus else l.limit_min end, d),
                  case when hi then '≤' else '<' end, shown(case l.condition_type when 'RANGE_NOMINAL' then l.nominal + l.tol_plus else l.limit_max end, d)) end
    when l.condition_type = 'RANGE_NOMINAL' then format('%s (−%s / +%s)', shown(l.nominal, d), shown(l.tol_minus, d), shown(l.tol_plus, d)) || open_
    when l.condition_type = 'RANGE_MINMAX' then format('%s … %s', shown(l.limit_min, d), shown(l.limit_max, d)) || open_
    when l.condition_type = 'MIN_ONLY' then case when lo then '≥ ' else '> ' end || shown(l.limit_min, d)
    when l.condition_type = 'MAX_ONLY' then case when hi then '≤ ' else '< ' end || shown(l.limit_max, d)
    when l.condition_type = 'EXACT' then '= ' || shown(l.exact_value, d)
    else coalesce(nullif(l.criterion_text, ''), nullif(l.reference_sample_ref, ''), '—') end
  from (select l.display_decimals::integer as d, coalesce(l.lower_inclusive, l.limit_inclusive) as lo, coalesce(l.upper_inclusive, l.limit_inclusive) as hi,
               case when l.limit_inclusive then '' else ' (không gồm hai giới hạn)' end as open_) x $$;

-- ---------------------------------------------------------------- Cong viec cua toi: mot phieu thuoc viec nao cua nguoi nay
-- Cung quy tac voi nut bam va cau tu choi (can_edit, not_independent, stopper).
create function qaf.work_kind(p_user integer, r qaf.iqc_record) returns text language plpgsql stable set search_path to qaf, pg_temp as $$
declare mine boolean := r.created_by = p_user; signed boolean; typed boolean; v_final boolean;
begin
  if r.status = 'APPROVED' then
    return case when exists (select 1 from record_confirmation c where c.record_id = r.id and c.user_id = p_user and c.round_no = r.confirm_round) then 'done' end;
  end if;
  if editable(r.status) then
    typed := may(p_user, 'iqc.change_iqcrecord', r.factory_id);
    if typed and (mine or r.revision_no > 1) then return case r.status when 'RETURNED' then 'returned' when 'REOPENED' then 'reopened' else 'draft' end; end if;
    return case when mine and r.revision_no = 1 and not typed and has_perm(p_user, 'iqc.change_iqcrecord') then 'blocked' end;
  end if;
  if r.status not in ('SUBMITTED', 'CHECKED') then return null; end if;
  if may(p_user, case r.status when 'SUBMITTED' then 'iqc.check_record' else 'iqc.approve_record' end, r.factory_id) and not_independent(p_user, r) is null then
    select c.final is not null into v_final from iqc_conclusion c where c.record_id = r.id;
    if not coalesce(v_final, false) then return 'old'; end if;
    if r.status = 'SUBMITTED' then return 'check'; end if;
    return case when stopper(r) is null then 'approve' else 'stuck' end;
  end if;
  signed := exists (select 1 from record_confirmation c where c.record_id = r.id and c.user_id = p_user and c.round_no = r.confirm_round);
  return case when signed or mine and r.revision_no = 1 then 'waiting' end;
end $$;

-- Mot dong cua danh sach.
create function qaf.lot_text(r qaf.iqc_record) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when r.lot_schema is null then coalesce(r.lot_no, '') else (select coalesce(string_agg(coalesce(l.auto_lot, '—') || case when l.manufacturer_lot is not null then ' (NSX ' || l.manufacturer_lot || ')' else '' end, '; ' order by l.line_no), '')
    from iqc_record_lot l where l.record_id = r.id) end $$;
create function qaf.list_row(r qaf.iqc_record) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', r.id, 'code', r.record_code, 'rev', r.revision_no, 'record', record_label(r.record_code, r.revision_no), 'form', g.form_code, 'factory', fa.name, 'object', ob.name, 'supplier', su.name, 'lots', lot_text(r),
    'received', r.received_date, 'inspected', r.inspection_date, 'status', r.status, 'status_name', status_name(r.status), 'conclusion', conclusion_name(c.final), 'chosen', conclusion_name(c.draft ->> 'final'), 'author', p.display_name, 'updated', r.updated_at)
  from form_version f join form g on g.id = f.form_id join master_item fa on fa.id = r.factory_id join master_item ob on ob.id = r.package_id left join master_item su on su.id = r.supplier_org_id
    left join iqc_conclusion c on c.record_id = r.id left join user_profile p on p.user_id = r.created_by where f.id = r.form_version_id $$;

-- p {q, lot, factory, object, supplier, form, status, conclusion, from, to, by: inspection, mine, all, limit, after: [ngay, ma, revision]}. Trang Web tron hai Database theo dung thu tu nay.
create function public.qaf_records(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); a record; b record; n integer := least(greatest(coalesce((p ->> 'limit')::integer, 20), 1), 200); q text := strip(p ->> 'q'); v_lot text := strip(p ->> 'lot'); ids bigint[]; out_ jsonb;
begin
  select * into a from parse_day(p ->> 'from'); select * into b from parse_day(p ->> 'to');
  if a.error is not null or b.error is not null then perform refuse('Khoảng ngày: ' || coalesce(a.error, b.error) || '.'); end if;   -- ngay sai khong am tham mo rong danh sach
  if coalesce(p ->> 'factory', '') !~ '^[0-9]{0,18}$' or coalesce(p ->> 'object', '') !~ '^[0-9]{0,18}$' or coalesce(p ->> 'supplier', '') !~ '^[0-9]{0,18}$' then perform refuse('Điều kiện lọc không hợp lệ.'); end if;
  ids := array(select r.id from iqc_record r where r.data_use = data_use_now()
    and (a.d is null or (case p ->> 'by' when 'inspection' then r.inspection_date else r.received_date end) >= a.d) and (b.d is null or (case p ->> 'by' when 'inspection' then r.inspection_date else r.received_date end) <= b.d)
    and (strip(p ->> 'factory') is null or r.factory_id = strip(p ->> 'factory')::bigint) and (strip(p ->> 'object') is null or r.package_id = strip(p ->> 'object')::bigint) and (strip(p ->> 'supplier') is null or r.supplier_org_id = strip(p ->> 'supplier')::bigint)
    and (strip(p ->> 'form') is null or exists (select 1 from form_version f join form g on g.id = f.form_id where f.id = r.form_version_id and g.form_code = strip(p ->> 'form')))
    and case when strip(p ->> 'status') is not null then r.status = strip(p ->> 'status') else coalesce((p ->> 'all')::boolean, false) or r.status <> 'SUPERSEDED' end
    and (strip(p ->> 'conclusion') is null or exists (select 1 from iqc_conclusion c where c.record_id = r.id and c.final = strip(p ->> 'conclusion')))
    and (v_lot is null or has(r.lot_no, v_lot) or exists (select 1 from iqc_record_lot l where l.record_id = r.id and starts_with(l.auto_lot, v_lot)))
    and (q is null or has(r.record_code, q) or has(r.lot_no, q) or has(r.coa_no, q) or has(r.container_no, q) or exists (select 1 from iqc_record_lot l where l.record_id = r.id and l.auto_lot = q)
      or exists (select 1 from master_item m where m.id in (r.package_id, r.supplier_org_id, r.manufacturer_org_id) and has_plain(m.name, q)) or exists (select 1 from master_item m where m.id = r.package_id and has(m.master_code, q)))
    and (not coalesce((p ->> 'mine')::boolean, false) or work_kind(u, r) in ('returned', 'reopened', 'draft', 'check', 'approve', 'stuck')));
  select coalesce(jsonb_agg(list_row(x) order by x.received_date desc, x.record_code collate "C" desc, x.revision_no desc), '[]') into out_ from (
    select r.* from iqc_record r where r.id = any(ids) and (p -> 'after' is null or p -> 'after' = 'null' or (r.received_date, r.record_code collate "C", r.revision_no) < ((p -> 'after' ->> 0)::date, p -> 'after' ->> 1, (p -> 'after' ->> 2)::integer))
     order by r.received_date desc, r.record_code collate "C" desc, r.revision_no desc limit n) x;
  return jsonb_build_object('db', (select db_code from db_setting), 'total', cardinality(ids), 'rows', out_);
end $$;

-- p {kind, factory, form, limit, offset}. sort: khoa de trang Web tron hai Database.
create function public.qaf_my_work(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); k text := strip(p ->> 'kind'); n integer := least(greatest(coalesce((p ->> 'limit')::integer, 20), 1), 200); out_ jsonb; todo constant text[] := array['returned', 'reopened', 'draft', 'check', 'approve', 'stuck'];
begin
  with w as materialized (
    select r.id, r.status, r.updated_at, work_kind(u, r) as kind from iqc_record r
     where r.data_use = data_use_now() and (is_open(r.status) or r.status = 'APPROVED' and exists (select 1 from record_confirmation c where c.record_id = r.id and c.user_id = u))
       and (strip(p ->> 'factory') is null or r.factory_id::text = strip(p ->> 'factory')) and (strip(p ->> 'form') is null or exists (select 1 from form_version f join form g on g.id = f.form_id where f.id = r.form_version_id and g.form_code = strip(p ->> 'form')))),
  s as (select w.*, case when k = any(array['waiting', 'done', 'old', 'blocked']) then 0 else case w.status when 'RETURNED' then 0 when 'REOPENED' then 1 when 'DRAFT' then 3 else 2 end end as part from w where case when k is null then w.kind = any(todo) else w.kind = k end),
  o as (select s.*, case when s.part in (0, 1, 2) and not coalesce(k = any(array['waiting', 'done', 'old', 'blocked']), false) then extract(epoch from s.updated_at) else - extract(epoch from s.updated_at) end as ord from s)
  select jsonb_build_object('db', (select db_code from db_setting),
    'counts', (select coalesce(jsonb_object_agg(kind, c), '{}') from (select kind, count(*) as c from w where kind is not null group by kind) z),
    'rows', (select coalesce(jsonb_agg(list_row(r) || jsonb_build_object('kind', z.kind, 'sort', jsonb_build_array(z.part, z.ord)) order by z.part, z.ord, z.id desc), '[]') from (select * from o order by part, ord, id desc limit n offset greatest(coalesce((p ->> 'offset')::integer, 0), 0)) z join iqc_record r on r.id = z.id)) into out_;
  return out_ || jsonb_build_object('no_factory', (select coalesce(jsonb_agg(d.name order by d.n), '[]') from (values (1, 'iqc.change_iqcrecord', 'nhập liệu'), (2, 'iqc.check_record', 'giám sát'), (3, 'iqc.approve_record', 'phê duyệt'), (4, 'iqc.reopen_record', 'mở lại')) d(n, perm, name)
      where has_perm(u, d.perm) and not exists (select 1 from user_factory_scope s where s.user_id = u and s.duty = duty_of(d.perm))));
end $$;

-- Nhung gi can de tao phieu va loc danh sach.
create function public.qaf_choices() returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord');
begin
  return jsonb_build_object(
    'forms', (select coalesce(jsonb_agg(jsonb_build_object('code', g.form_code, 'title', g.title, 'object_type', object_type(v), 'version', v.version_label) order by g.form_code), '[]') from form g join form_version v on v.form_id = g.id and v.status = 'EFFECTIVE' where g.module_code = 'M02'),
    'all_forms', (select coalesce(jsonb_agg(g.form_code order by g.form_code), '[]') from form g where g.module_code = 'M02'),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'type', m.type_prefix, 'code', m.master_code, 'name', m.name) order by m.type_prefix, m.master_code), '[]') from master_item m where m.status = 'ACTIVE'
        and (m.type_prefix in ('FAC', 'PKG', 'MAT') or m.type_prefix = 'ORG' and m.attrs ->> 'org_role' in ('SUPPLIER', 'BOTH'))),
    'entry_factories', (select coalesce(jsonb_agg(s.factory_id order by s.factory_id), '[]') from user_factory_scope s where s.user_id = u and s.duty = 'ENTRY' and has_perm(u, 'iqc.add_iqcrecord')));
end $$;

-- ---------------------------------------------------------------- Canh bao dau phieu (khong chan)
create function qaf.lot_totals(p_record bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when count(*) = 0 or count(lot_qty) = 0 then 'Chưa khai báo' else (select string_agg(num(z.s) || ' ' || z.u, ' + ' order by z.first) from (select coalesce(nullif(m.attrs ->> 'symbol', ''), m.name, '(chưa có đơn vị)') as u, sum(x.lot_qty) as s, min(x.line_no) as first
      from iqc_record_lot x left join master_item m on m.id = x.qty_uom_id where x.record_id = p_record and x.lot_qty is not null group by 1) z) || case when count(*) > count(lot_qty) then format(' (%s dòng chưa có số lượng)', count(*) - count(lot_qty)) else '' end end
  from iqc_record_lot where record_id = p_record $$;
create function qaf.names_of(p text[], k integer) returns text language sql immutable set search_path to '' as $$ select array_to_string(p[1:k], '; ') || case when cardinality(p) > k then ' …' else '' end $$;

-- Phieu khac cung doi tuong, nha cung cap, so lo. Trang Web hoi ca Database kia.
create function qaf.same_lot(p_object bigint, p_supplier bigint, p_numbers text[], p_plain boolean, p_not uuid) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select distinct r.record_code::text from iqc_record r where r.package_id = p_object and r.supplier_org_id = p_supplier and r.data_use = data_use_now() and r.record_uid is distinct from p_not and r.status <> 'CANCELLED'
    and case when p_plain then upper(r.lot_no) = any(select upper(x) from unnest(p_numbers) x) else exists (select 1 from iqc_record_lot l where l.record_id = r.id and l.manufacturer_lot = any(p_numbers)) end order by 1 limit 5) $$;
create function public.qaf_same_lot(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
begin
  perform need('iqc.view_iqcrecord');
  return to_jsonb(same_lot((p ->> 'object')::bigint, (p ->> 'supplier')::bigint, array(select jsonb_array_elements_text(p -> 'numbers')), (p ->> 'plain')::boolean, (p ->> 'not')::uuid));
end $$;
create function qaf.lot_numbers(r qaf.iqc_record) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select case when r.lot_schema is null then array_remove(array[r.lot_no::text], null) else array(select distinct l.manufacturer_lot::text from iqc_record_lot l where l.record_id = r.id and l.manufacturer_lot is not null order by 1) end $$;

create function qaf.warnings(r qaf.iqc_record, f qaf.form_version) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare w text[] := '{}'; t text; dup text[]; x text[]; k record;
begin
  if r.lot_schema is null and r.production_date > r.received_date then w := w || 'Ngày sản xuất sau ngày nhận — hãy kiểm tra lại.'::text; end if;
  if r.coa_issue_date > r.received_date then w := w || 'Ngày phát hành COA sau ngày nhận — hãy kiểm tra lại.'::text; end if;
  if r.lot_schema is not null then
    if editable(r.status) then w := w || array(select 'Chưa nộp được: ' || m from unnest(lots_mixed(r, f)) m); end if;
    select string_agg(lot_words(l), '; ' order by l.line_no) into t from iqc_record_lot l where l.record_id = r.id and l.production_date > r.received_date;
    if t is not null then w := w || ('Ngày sản xuất sau ngày nhận, hãy kiểm tra lại: ' || t); end if;
    select string_agg(lot_words(l), '; ' order by l.line_no) into t from iqc_record_lot l where l.record_id = r.id and l.expiry_date < r.received_date;
    if t is not null then w := w || ('Đã hết hạn sử dụng vào ngày nhận: ' || t); end if;
    if exists (select 1 from iqc_record_lot l where l.record_id = r.id group by l.production_date, l.manufacturer_lot having count(*) > 1) then w := w || 'Có dòng lô trùng cả ngày sản xuất và số lô nhà sản xuất. Hệ thống không tự gộp; hãy kiểm tra lại.'::text; end if;
    select count(*) > 0 and count(*) = count(*) filter (where l.lot_qty is not null and l.qty_uom_id = r.qty_uom_id) and sum(l.lot_qty) <> r.received_qty as odd into k from iqc_record_lot l where l.record_id = r.id;
    if k.odd then w := w || format('Tổng số lượng các lô (%s) khác số lượng nhận (%s).', lot_totals(r.id), num(r.received_qty)); end if;
  end if;
  if r.supplier_org_id is not null and cardinality(lot_numbers(r)) > 0 then
    dup := same_lot(r.package_id, r.supplier_org_id, lot_numbers(r), r.lot_schema is null, r.record_uid);
    if cardinality(dup) > 0 then w := w || (case when r.lot_schema is null then format('Đã có phiếu khác cùng %s + nhà cung cấp + lô: ', object_word(object_type(f))) else 'Đã có phiếu khác cùng đối tượng, nhà cung cấp và số lô nhà sản xuất: ' end || array_to_string(dup, ', ')); end if;
  end if;
  select string_agg(format('%s (%s mẫu)', m.name, a.sample_n), ', ' order by i.display_order, i.id) into t from iqc_sampling_applied a join master_item m on m.id = a.indicator_id
    left join iqc_indicator_result i on i.record_id = r.id and i.indicator_id = a.indicator_id where a.record_id = r.id and a.lot_short;
  if t is not null then w := w || format('Số lượng lô ít hơn số mẫu mà kế hoạch yêu cầu: %s. Số mẫu và Ac/Re được giữ nguyên, chưa thể kết luận.', t); end if;
  if editable(r.status) then
    select string_agg(distinct m.name collate "C", ', ') into t from iqc_sampling_applied a join master_item m on m.id = a.sample_uom_id where a.record_id = r.id and a.unit_state = 'NEED_UNITS';
    if t is not null then w := w || format('Số lượng lô tính theo %s, đơn vị lấy mẫu là %s: hệ thống không tự quy đổi. Hãy nhập số đơn vị lấy mẫu có trong lô ở phần kế hoạch lấy mẫu.', (select name from master_item where id = r.qty_uom_id), t); end if;
    x := array(select m.name from iqc_sampling_applied a join master_item m on m.id = a.indicator_id left join iqc_indicator_result i on i.record_id = r.id and i.indicator_id = a.indicator_id
                where a.record_id = r.id and a.unit_state = 'NO_UNIT' order by i.display_order, i.id);
    if cardinality(x) > 0 then
      w := w || format('Tiêu chuẩn chưa khai báo đơn vị lấy mẫu cho %s chỉ tiêu (%s) nên không so sánh số lượng lô với số mẫu. Người kiểm tra tự xác nhận lô đủ số đơn vị để lấy mẫu, hoặc nhập số đơn vị ở phần kế hoạch lấy mẫu.', cardinality(x), names_of(x, 4));
    end if;
    w := w || array(select 'Bảng AQL có ô xung đột hoặc chưa xác minh, chỉ dùng cho dữ liệu FAKE: ' || m from unnest(plan_marks(r.id, false)) m);
    w := w || array(select format('%s %s: quan hệ với %s chưa được xác nhận trong Master Data. Chỉ dùng cho nháp và thử nghiệm FAKE.', form_labels(f) ->> y.k, o.name, m.name)
      from (values (1, 'supplier_org', 'SUPPLIER', r.supplier_org_id), (2, 'manufacturer_org', 'MANUFACTURER', r.manufacturer_org_id)) y(n, k, side, id) join master_item o on o.id = y.id join master_item m on m.id = r.package_id where linked(r.package_id, y.side) is null order by y.n);
  end if;
  if coalesce(nullif(f.layout ->> 'indicator_source', ''), 'FORM') = 'FORM' and r.standard_set_version_id is not null then
    select string_agg(m.name, '; ' order by l.display_order, l.id) into t from standard_line l join master_item m on m.id = l.indicator_id where l.version_id = r.standard_set_version_id
      and m.master_code not in (select e ->> 'par' from jsonb_array_elements(coalesce(f.layout -> 'indicators', '[]') || coalesce(f.layout -> 'conditions', '[]')) e where e ->> 'par' is not null);
    if t is not null then w := w || ('Tiêu chuẩn có chỉ tiêu không nằm trong biểu mẫu này nên không được kiểm tra: ' || t); end if;
  end if;
  select string_agg(coalesce(v.label, y.key) || ': ' || coalesce(value_text(v.id, y.value), y.value #>> '{}'), '; ' order by y.key) into t from jsonb_each(record_values(r.extra)) y
    left join lateral (select w1.id, w1.label from field_version w1 join field_library b on b.id = w1.field_id where b.field_key = y.key order by w1.version_no desc limit 1) v on true
   where y.value <> 'null' and not exists (select 1 from business_fields(f) b where b.key = y.key);
  if t is not null then w := w || ('Giá trị giữ lại từ phiên bản biểu mẫu trước, không còn trong biểu mẫu này: ' || t); end if;
  return w;
end $$;

-- ---------------------------------------------------------------- Trang phieu
create function qaf.record_flags(p_user integer, r qaf.iqc_record) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  with s as (select r.data_use = data_use_now() as open_, can_edit(p_user, r) as edit, may(p_user, 'iqc.reopen_record', r.factory_id) as reopen,
    case when r.status in ('SUBMITTED', 'CHECKED') then may(p_user, case r.status when 'SUBMITTED' then 'iqc.check_record' else 'iqc.approve_record' end, r.factory_id) and not_independent(p_user, r) is null else false end as step)
  select jsonb_build_object('editable', open_ and edit, 'can_submit', open_ and edit and may(p_user, 'iqc.submit_record', r.factory_id), 'can_check', open_ and step and r.status = 'SUBMITTED' and stopper(r) is null, 'can_approve', open_ and step and r.status = 'CHECKED' and stopper(r) is null,
    'can_return', open_ and step, 'can_restd', open_ and reopen and r.revision_no > 1 and editable(r.status), 'can_cancel', open_ and is_open(r.status) and (r.created_by = p_user and may(p_user, 'iqc.cancel_record', r.factory_id) or reopen),
    'can_reopen', open_ and reopen and r.status = 'APPROVED' and not exists (select 1 from iqc_record x where x.record_uid = r.record_uid and is_open(x.status))) from s $$;

create function qaf.auto_label(p_key text) returns text language sql immutable set search_path to '' as $$ select case p_key
  when 'object_code' then 'Mã đối tượng'
  when 'object_group' then 'Nhóm đối tượng'
  when 'object_ref' then 'Mã tham chiếu của đối tượng'
  when 'supplier_code' then 'Mã nhà cung cấp'
  when 'manufacturer_code' then 'Mã nhà sản xuất'
  when 'factory_code' then 'Mã nhà máy'
  when 'factory_ref' then 'Mã tham chiếu của nhà máy'
  when 'std_version' then 'Bộ tiêu chuẩn và phiên bản'
  when 'std_source' then 'Nguồn tiêu chuẩn'
  when 'std_validity' then 'Hiệu lực tiêu chuẩn'
  when 'std_sampling' then 'Phương thức lấy mẫu áp dụng'
  when 'record_code' then 'Mã phiếu'
  when 'record_author' then 'Người lập'
  when 'record_created' then 'Thời gian lập'
  when 'record_status' then 'Trạng thái phiếu'
  when 'record_form' then 'Phiên bản biểu mẫu'
  when 'calc_indicators' then 'Số chỉ tiêu kiểm tra'
  when 'calc_samples' then 'Số mẫu đã nhập'
  when 'calc_failed' then 'Số mẫu không đạt'
  when 'calc_pass_rate' then 'Tỷ lệ mẫu đạt' else p_key end $$;

-- Lua chon cua mot truong danh muc loi.
create function qaf.core_choices(p_user integer, r qaf.iqc_record, f qaf.form_version, p_key text) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare c record; cur bigint := (to_jsonb(r) ->> (p_key || '_id'))::bigint; o jsonb; ids bigint[]; hint text := ''; v_org boolean := p_key in ('supplier_org', 'manufacturer_org');
begin
  select * into c from core_fields() x where x.key = p_key;
  if v_org then
    ids := linked(r.package_id, case p_key when 'supplier_org' then 'SUPPLIER' else 'MANUFACTURER' end);
    hint := case when ids is not null then 'Chỉ hiện đơn vị đã liên kết với đối tượng.' else 'Chưa có quan hệ nào được xác nhận cho đối tượng này. Danh sách chỉ gồm các đơn vị có vai trò phù hợp, không phải quan hệ hợp lệ; chỉ dùng cho nháp và thử nghiệm FAKE.' end;
    if ids is null and is_real() then ids := '{}'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_array(m.id::text, case when c.prefix in ('FAC', 'UOM') then m.name else m.master_code || ' — ' || m.name end) order by m.master_code), '[]') into o from master_item m
    where m.type_prefix = case p_key when 'package' then object_type(f) else c.prefix end and (m.id = cur or m.status = 'ACTIVE' and (c.org is null or m.attrs ->> 'org_role' = any(c.org)) and (not v_org or ids is null or m.id = any(ids))
      and (p_key <> 'factory' or may(p_user, 'iqc.change_iqcrecord', m.id)));
  return jsonb_build_object('hint', hint, 'options', o) || case when p_key = 'factory' and jsonb_array_length(o) = 1 then '{"ro": true, "hint": "Tài khoản của bạn được giao nhập liệu tại một nhà máy."}'::jsonb else '{}' end;
end $$;

create function qaf.page_cell(p_user integer, r qaf.iqc_record, f qaf.form_version, i jsonb, p_editable boolean, p_names jsonb, p_loaded jsonb) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare k text := i ->> 'key'; c record; b record; m record; snap jsonb := case when not editable(r.status) then r.extra -> 'snapshot' end; v jsonb; o jsonb := jsonb_build_object('kind', i ->> 'kind', 'key', i ->> 'key', 'view', coalesce(i -> 'view', '{}')); t text; w record;
begin
  if i ->> 'kind' in ('auto', 'attr') then
    return o || jsonb_build_object('label', coalesce(nullif(i ->> 'label', ''), case when i ->> 'kind' = 'auto' then auto_label(k) else (select x.label from field_version x where x.id = (i ->> 'fv')::bigint) end), 'ro', true, 'text', p_loaded ->> (i ->> 'kind' || '-' || k));
  end if;
  select * into c from core_fields() x where x.key = k;
  if c.key is not null then
    select x.widget, y.data_type into w from field_version x join field_library y on y.id = x.field_id where x.id = (i ->> 'fv')::bigint;
    o := o || jsonb_build_object('group', 'fields', 'label', p_names ->> k, 'type', case c.kind when 'FK' then 'master_ref' when 'QTY' then 'decimal' else lower(c.kind) end, 'widget', coalesce(nullif(i ->> 'widget', ''), w.widget),
      'star', coalesce((i ->> 'required')::boolean, false), 'ro', not p_editable);
    if c.kind = 'FK' then
      select * into m from master_item x where x.id = (to_jsonb(r) ->> (k || '_id'))::bigint;
      t := case when m.id is null then '' when snap -> 'master' -> k ->> 'id' = m.id::text then case when k in ('factory', 'qty_uom') then snap -> 'master' -> k ->> 'name' else (snap -> 'master' -> k ->> 'code') || ' — ' || (snap -> 'master' -> k ->> 'name') end
                when k in ('factory', 'qty_uom') then m.name else m.master_code || ' — ' || m.name end;
      return o || jsonb_build_object('value', coalesce(m.id::text, ''), 'text', t) || case when p_editable then core_choices(p_user, r, f, k) else '{}' end;
    end if;
    t := case c.kind when 'QTY' then num(r.received_qty) when 'TIME' then to_char(r.received_time, 'HH24:MI') else to_jsonb(r) ->> k end;
    return o || jsonb_build_object('value', coalesce(t, ''), 'text', coalesce(case when c.kind = 'DATE' then dmy(t::date) else t end, ''));
  end if;
  select * into b from business_fields(f) x where x.key = k;
  v := nullif(record_values(r.extra) -> k, 'null');
  return o || jsonb_build_object('group', 'extra', 'label', b.label, 'type', b.data_type, 'widget', b.widget, 'unit', b.unit, 'star', b.required, 'ro', not p_editable or b.locked, 'value', coalesce(v #>> '{}', ''),
    'text', coalesce((select (z ->> 'code') || ' — ' || (z ->> 'name') from (select snap -> 'links' -> k) q(z) where z is not null and z <> 'null'), case b.data_type when 'pass_fail' then result_name(v #>> '{}') end, value_text((i ->> 'fv')::bigint, v), ''))
    || case when p_editable and not b.locked and b.data_type = 'enum' then jsonb_build_object('options', (select coalesce(jsonb_agg(jsonb_build_array(z ->> 'code', z ->> 'label') order by n), '[]') from jsonb_array_elements(b.options) with ordinality q(z, n) where coalesce((z ->> 'active')::boolean, true) or z -> 'code' = v))
            when p_editable and not b.locked and b.data_type = 'master_ref' then jsonb_build_object('options', (select coalesce(jsonb_agg(jsonb_build_array(z.master_code, z.master_code || ' — ' || z.name) order by z.master_code), '[]') from master_item z where z.type_prefix = b.master_type and (z.status = 'ACTIVE' or z.master_code = v #>> '{}'))) else '{}' end;
end $$;

create function qaf.page_groups(p_user integer, r qaf.iqc_record, f qaf.form_version, p_editable boolean) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare v_loaded jsonb := loaded_values(r, f) || coalesce(case when not editable(r.status) then r.extra -> 'snapshot' -> 'loaded' end, '{}'); names jsonb := form_labels(f); g record; out_ jsonb := '[]'; cells jsonb;
begin
  if f.layout ->> 'schema' = 'form_layout.v2' then
    for g in select x.v ->> 'key' as key, x.v ->> 'title' as title, coalesce(x.v -> 'view', '{}') as view, x.v -> 'items' as items from jsonb_array_elements(f.layout -> 'groups') with ordinality x(v, n) order by x.n loop
      select jsonb_agg(page_cell(p_user, r, f, i.v, p_editable, names, v_loaded) order by i.n) into cells from jsonb_array_elements(g.items) with ordinality i(v, n)
       where not (r.lot_schema is not null and i.v ->> 'kind' = 'field' and i.v ->> 'key' in ('production_date', 'lot_no', 'received_qty', 'qty_uom'));
      if cells is not null then out_ := out_ || jsonb_build_object('key', g.key, 'title', g.title, 'view', g.view, 'cells', cells); end if;
    end loop;
  else
    for g in select 'general' as key, 'Thông tin chung và thông tin lô' as title, false as lid union all select 'lid', 'Kiểm tra với nắp', true loop      -- trang co dinh cua bieu mau doi dau
      select jsonb_agg(page_cell(p_user, r, f, jsonb_build_object('kind', 'field', 'key', i.key, 'fv', i.fv, 'required', i.required, 'widget', i.widget), p_editable, names, v_loaded) order by i.pos) into cells from form_items(f) i
       where starts_with(i.key, 'lid_') = g.lid and not (r.lot_schema is not null and i.key in ('production_date', 'lot_no', 'received_qty', 'qty_uom'));
      out_ := out_ || jsonb_build_object('key', g.key, 'title', g.title, 'view', '{}'::jsonb, 'cells', cells);
    end loop;
  end if;
  return out_;
end $$;

create function qaf.limit_text(l qaf.standard_line) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('lo', num(x.lo), 'hi', num(x.hi), 'exact', num(x.exact), 'lo_inc', coalesce(l.lower_inclusive, l.limit_inclusive), 'hi_inc', coalesce(l.upper_inclusive, l.limit_inclusive), 'text', limits_text(l)) from limits(l) x $$;

create function public.qaf_record(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); r iqc_record; f form_version; o iqc_record; fl jsonb; e boolean; v standard_set_version; stop text[]; s record; notes text[] := '{}'; v_notice text;
begin
  select * into r from iqc_record where id = p_id;
  if r.id is null then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  if r.data_use <> data_use_now() and not (data_use_now() = 'OFFICIAL' and r.data_use = 'UAT' and has_perm(u, 'iqc.view_uat_records')) then perform refuse('Bạn không có quyền xem phiếu này.', 'NOT_ALLOWED'); end if;
  select * into f from form_version where id = r.form_version_id; select * into v from standard_set_version where id = r.standard_set_version_id;
  fl := record_flags(u, r); e := (fl ->> 'editable')::boolean;
  if (fl ->> 'can_submit')::boolean then stop := submit_problems(r, f); end if;
  select * into o from iqc_record x where x.record_uid = r.record_uid and x.revision_no < r.revision_no order by x.revision_no desc limit 1;
  if o.id is not null then
    if o.standard_set_version_id is distinct from r.standard_set_version_id then notes := notes || format('Tiêu chuẩn áp dụng khác Revision trước (%s → %s).', coalesce(version_label(o.standard_set_version_id), '—'), coalesce(version_label(r.standard_set_version_id), '—')); end if;
    if o.form_version_id <> r.form_version_id then notes := notes || format('Phiên bản biểu mẫu khác Revision trước (%s → %s).', (select version_label from form_version where id = o.form_version_id), f.version_label); end if;
    if o.rule_version is distinct from r.rule_version then notes := notes || format('Phiên bản quy tắc tính khác Revision trước (%s → %s).', o.rule_version, r.rule_version); end if;
  end if;
  if is_open(r.status) and r.std_state = 'OK' then
    select * into s from resolve_standard(coalesce(nullif(f.layout ->> 'standard_group', ''), 'STD02'), r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date);
    if s.state <> 'OK' or s.version_id <> r.standard_set_version_id then
      v_notice := case s.state when 'OK' then format('Hiện có tiêu chuẩn khác áp dụng cho lô này: %s.', version_label(s.version_id)) when 'MISSING' then 'Tiêu chuẩn của phiếu không còn hiệu lực vào ngày kiểm tra và chưa có bản khác.' else 'Hiện có nhiều tiêu chuẩn cùng khớp lô này (xung đột).' end;
    end if;
  end if;
  return record_answer(p_id) || jsonb_build_object('db', (select db_code from db_setting), 'code', r.record_code, 'rev', r.revision_no, 'uid', r.record_uid, 'data_use', r.data_use,
    'form', jsonb_build_object('code', (select form_code from form where id = f.form_id), 'title', (select title from form where id = f.form_id), 'version', f.version_label, 'view', coalesce(f.layout -> 'view', '{}')),
    'flags', fl, 'why', why_not(u, r), 'stop', to_jsonb(coalesce(stop, '{}')), 'warnings', to_jsonb(warnings(r, f)), 'notes', to_jsonb(notes), 'std_notice', v_notice, 'std_misfit', case when is_open(r.status) then standard_misfit(r) end,
    'groups', page_groups(u, r, f, e), 'note', coalesce(r.note, ''), 'reopen_reason', r.reopen_reason, 'author', (select display_name from user_profile where user_id = r.created_by), 'created_at', r.created_at,
    'std', case when v.id is not null then jsonb_build_object('label', version_label(v.id), 'name', (select name from standard_set where id = v.standard_set_id), 'source', v.source_reference, 'from', v.valid_from, 'to', v.valid_to, 'status', v.status) end,
    'lots', case when r.lot_schema is not null then jsonb_build_object('nsx', v.nsx_rule is distinct from 'NOT_APPLICABLE', 'ml', coalesce(v.mfr_lot_rule = 'REQUIRED', false), 'totals', lot_totals(r.id),
        'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'line', l.line_no, 'pd', l.production_date, 'auto', l.auto_lot, 'ml', l.manufacturer_lot, 'qty', num(l.lot_qty), 'uom', l.qty_uom_id, 'uom_name', m.name, 'exp', l.expiry_date) order by l.line_no), '[]') from iqc_record_lot l left join master_item m on m.id = l.qty_uom_id where l.record_id = r.id),
        'uoms', case when e then (select coalesce(jsonb_agg(jsonb_build_array(m.id::text, m.name) order by m.master_code), '[]') from master_item m where m.type_prefix = 'UOM' and (m.status = 'ACTIVE' or m.id in (select qty_uom_id from iqc_record_lot where record_id = r.id))) end) end,
    'units', case when e then (select coalesce(jsonb_agg(jsonb_build_object('key', z.k, 'unit', z.name, 'n', z.n, 'value', z.v) order by z.k), '[]') from (select coalesce(a.sample_uom_id, 0) as k, max(m.name) as name, max(a.sample_n) as n, max(num(a.available_qty)) as v from iqc_sampling_applied a left join master_item m on m.id = a.sample_uom_id
        where a.record_id = r.id and a.sample_n > 0 and a.sample_uom_id is distinct from r.qty_uom_id or a.record_id = r.id and a.sample_n > 0 and a.sample_uom_id is null group by 1) z) else '[]' end,
    'conditions', (select coalesce(jsonb_agg(jsonb_build_object('code', c.code, 'label', coalesce(m.name, c.label), 'standard', case when l.id is not null then limits_text(l) end, 'result', coalesce(t.result, 'INCOMPLETE'), 'na_ok', coalesce(l.na_allowed, false)) order by c.pos), '[]')
        from conditions_of(r.id, f.layout, r.standard_set_version_id) c left join master_item m on m.id = c.par_id left join iqc_condition_result t on t.record_id = r.id and t.condition_code = c.code left join standard_line l on l.version_id = r.standard_set_version_id and l.indicator_id = c.par_id),
    'samples', (select coalesce(jsonb_agg(jsonb_build_object('id', i.indicator_id, 'name', m.name, 'type', l.result_type, 'na_ok', coalesce(l.na_allowed, false), 'unit', case when un.id is not null then coalesce(un.attrs ->> 'symbol', '') end, 'limits', case when l.id is not null then limit_text(l) end, 'method', l.method_text,
        'editable', e and l.id is not null, 'basis', a.basis, 'aql', num(a.aql), 'letter', a.code_letter, 'accept_rule', a.accept_rule, 'sample_unit', su.name, 'unit_state', a.unit_state, 'short', a.lot_short,
        'cells', (select coalesce(jsonb_agg(jsonb_build_array(x.sample_no, case x.state when 'ENTERED' then coalesce(num(x.value_num), x.value_pf) when 'NA' then 'N/A' else '' end, x.judge) order by x.sample_no), '[]') from iqc_sample_result x where x.indicator_result_id = i.id)) order by i.display_order, i.id), '[]')
        from iqc_indicator_result i join master_item m on m.id = i.indicator_id left join iqc_sampling_applied a on a.record_id = r.id and a.indicator_id = i.indicator_id left join standard_line l on l.id = a.standard_line_id left join master_item un on un.id = l.uom_id left join master_item su on su.id = a.sample_uom_id where i.record_id = r.id),
    'decision', (select jsonb_build_object('final', c.final, 'final_name', conclusion_name(c.final), 'reason', c.reason, 'acceptance_conditions', c.acceptance_conditions, 'total', num(coalesce(c.lot_total_qty, r.received_qty)), 'accepted_qty', num(c.accepted_qty), 'rejected_qty', num(c.rejected_qty), 'partial_scope', c.partial_scope, 'use_conditions', c.use_conditions,
        'by', (select display_name from user_profile where user_id = coalesce(c.chosen_by, (c.draft ->> 'by')::integer)), 'draft', c.draft - 'by') from iqc_conclusion c where c.record_id = r.id),
    'confirms', (select coalesce(jsonb_agg(jsonb_build_object('round', c.round_no, 'level', c.level, 'name', c.full_name, 'at', c.confirmed_at, 'comment', c.comment, 'now', c.round_no = r.confirm_round) order by c.id), '[]') from record_confirmation c where c.record_id = r.id),
    'returned', case when r.status = 'RETURNED' then (select jsonb_build_object('reason', h.reason, 'at', h.at, 'name', p.display_name) from record_status_history h join user_profile p on p.user_id = h.by_user where h.record_id = r.id and h.to_status = 'RETURNED' order by h.at desc, h.id desc limit 1) end,
    'revisions', (select jsonb_agg(jsonb_build_object('id', x.id, 'rev', x.revision_no, 'status', x.status, 'status_name', status_name(x.status), 'standard', version_label(x.standard_set_version_id)) order by x.revision_no) from iqc_record x where x.record_uid = r.record_uid),
    'same_lot', case when r.supplier_org_id is not null and cardinality(lot_numbers(r)) > 0 then jsonb_build_object('object', r.package_id, 'supplier', r.supplier_org_id, 'numbers', to_jsonb(lot_numbers(r)), 'plain', r.lot_schema is null, 'not', r.record_uid) end);
end $$;

-- Mo phieu bang ma: Revision moi nhat.
create function public.qaf_record_find(p_code text) returns bigint language plpgsql stable security definer set search_path to qaf, pg_temp as $$
begin perform need('iqc.view_iqcrecord'); return (select id from iqc_record where record_code = p_code order by revision_no desc limit 1); end $$;

create function public.qaf_record_history(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); r iqc_record; o bigint;
begin
  select * into r from iqc_record where id = p_id;
  if r.id is null or r.data_use <> data_use_now() and not has_perm(u, 'iqc.view_uat_records') then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  select id into o from iqc_record x where x.record_uid = r.record_uid and x.revision_no = r.revision_no - 1;
  return jsonb_build_object('record', record_label(r.record_code, r.revision_no),
    'names', (select coalesce(jsonb_object_agg(distinct m.master_code, m.name), '{}') from iqc_record x join iqc_indicator_result i on i.record_id = x.id join master_item m on m.id = i.indicator_id where x.record_uid = r.record_uid),
    'steps', (select coalesce(jsonb_agg(jsonb_build_object('rev', x.revision_no, 'from', status_name(h.from_status), 'to', status_name(h.to_status), 'name', p.display_name, 'at', h.at, 'reason', h.reason) order by h.at, h.id), '[]') from iqc_record x join record_status_history h on h.record_id = x.id left join user_profile p on p.user_id = h.by_user where x.record_uid = r.record_uid),
    'confirms', (select coalesce(jsonb_agg(jsonb_build_object('rev', x.revision_no, 'round', c.round_no, 'level', c.level, 'name', c.full_name, 'at', c.confirmed_at, 'comment', c.comment) order by x.revision_no, c.id), '[]') from iqc_record x join record_confirmation c on c.record_id = x.id where x.record_uid = r.record_uid),
    'audit', (select coalesce(jsonb_agg(jsonb_build_object('at', z.at, 'user', z.username, 'action', z.action, 'record', z.entity_id, 'before', z.before, 'after', z.after) order by z.at, z.id), '[]') from (
        select a.id, a.at, a.username::text, a.action::text, a.entity_id::text, a.before, a.after from audit_log a where a.entity = 'iqc_record' and a.entity_id in (select record_label(x.record_code, x.revision_no) from iqc_record x where x.record_uid = r.record_uid)
        union all select d.id, d.at, w.username, 'TYPING', record_label(x.record_code, x.revision_no), k.b, k.a from iqc_record x join iqc_draft_change d on d.record_id = x.id join auth_user w on w.id = d.user_id cross join lateral ranges(d.changes) k where x.record_uid = r.record_uid) z),
    'versus_previous', case when o is not null then diff(snapshot(o), snapshot(r.id)) end);
end $$;

-- ---------------------------------------------------------------- Doi tieu chuan cua phieu mo lai (QD230)
-- Chi nguoi co quyen mo lai phieu, co ly do, sau khi xem truoc. Ket qua cu chi giu khi van tra loi dung cau hoi do. Revision da duyet khong bi dung toi.
create function qaf.question(p_line bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('cách ghi kết quả', case l.result_type when 'NUMERIC' then 'Số đo' when 'PASS_FAIL' then 'Đạt / Không đạt' else l.result_type end, 'đơn vị đo', coalesce(u.name, ''), 'phương pháp', coalesce(squash(l.method_text), ''), 'mẫu chuẩn', coalesce(squash(l.reference_sample_ref), ''),
    'đơn vị lấy mẫu', coalesce(s.name, ''), 'lượng của một mẫu', case when l.sample_amount is not null then num(l.sample_amount) || ' ' || w.name else '' end) || case when l.result_type = 'PASS_FAIL' then jsonb_build_object('yêu cầu', coalesce(squash(limits_text(l)), '')) else '{}' end
  from standard_line l left join master_item u on u.id = l.uom_id left join master_item s on s.id = l.sample_uom_id left join master_item w on w.id = l.sample_amount_uom_id where l.id = p_line $$;
create function qaf.differs(p_old bigint, p_new bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when p_new is null then 'không có trong tiêu chuẩn mới' when p_old is null then 'chỉ tiêu' else coalesce((select string_agg(k.k, '; ' order by array_position(array['cách ghi kết quả', 'đơn vị đo', 'phương pháp', 'mẫu chuẩn', 'đơn vị lấy mẫu', 'lượng của một mẫu', 'yêu cầu'], k.k))
    from question(p_old) a, question(p_new) b, jsonb_object_keys(b) k(k) where coalesce(a ->> k.k, '') <> b ->> k.k), '') end $$;

create function qaf.line_facts(l qaf.standard_line, n integer, ac integer, re integer, aql numeric, letter text, p_table bigint, p_plan boolean) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('Kiểu', case l.result_type when 'NUMERIC' then 'Số đo' when 'PASS_FAIL' then 'Đạt / Không đạt' else l.result_type end, 'Giới hạn', coalesce(squash(limits_text(l)), '') || case when l.result_type = 'NUMERIC' and x.unit <> '' then ' ' || x.unit else '' end, 'Đơn vị', coalesce(nullif(x.unit, ''), '—'),
    'Số mẫu', case when p_plan then n::text else '—' end, 'Ac/Re', case when p_plan and ac is not null then ac || '/' || re else '—' end, 'AQL', case when p_plan and aql is not null then num(aql) || ' · mã ' || coalesce(letter, 'None') else '—' end,
    'Bảng lấy mẫu', case when p_plan and p_table is not null then (select s.code || ' ' || v.version_label from sampling_standard_version v join sampling_standard s on s.id = v.sampling_standard_id where v.id = p_table) when p_plan then 'Số mẫu cố định' else '—' end,
    'Quy tắc', case coalesce(l.accept_rule, 'COUNT') when 'ALL' then 'Tất cả mẫu phải đạt' else 'Đếm số không phù hợp' end, 'Phương pháp', coalesce(squash(l.method_text), '—'), 'Đơn vị lấy mẫu', coalesce((select name from master_item where id = l.sample_uom_id), '—'), 'N/A', case when l.na_allowed then 'Cho phép' else 'Không' end)
  from (select coalesce((select coalesce(nullif(m.attrs ->> 'symbol', ''), m.name) from master_item m where m.id = l.uom_id), '') as unit) x $$;
create function qaf.stored_facts(p_record bigint, p_version bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$   -- {chi tieu: dieu kien, theo ke hoach dang luu}
  select coalesce(jsonb_object_agg(i.indicator_id, line_facts(l, a.sample_n, a.ac, a.re, a.aql, a.code_letter, a.ss_version_id, a.record_id is not null)), '{}') from iqc_indicator_result i join standard_line l on l.version_id = p_version and l.indicator_id = i.indicator_id
    left join iqc_sampling_applied a on a.record_id = p_record and a.indicator_id = i.indicator_id where i.record_id = p_record $$;
create function qaf.version_rules(p_version bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('Hiệu lực', dmy(valid_from) || ' – ' || coalesce(dmy(valid_to), 'nay'), 'Ngày sản xuất', case nsx_rule when 'REQUIRED' then 'Bắt buộc' when 'NOT_APPLICABLE' then 'Không áp dụng' else 'Chưa khai báo' end,
    'Số lô nhà sản xuất', case mfr_lot_rule when 'REQUIRED' then 'Bắt buộc' when 'OPTIONAL' then 'Tùy chọn' else 'Chưa khai báo' end, 'Nguồn', coalesce(squash(source_reference), '—')) from standard_set_version where id = p_version $$;

-- Mo phieu de doi: kiem dieu kien, tim tieu chuan moi. mark: dau cua dung nhung gi da xem truoc.
create function qaf.open_restandard(p_user integer, p_id bigint, out r qaf.iqc_record, out new_version bigint, out mark text) language plpgsql set search_path to qaf, pg_temp as $$
declare f form_version; s record;
begin
  r := lock_record(p_id);
  if r.revision_no < 2 then perform refuse('Chức năng này chỉ dùng cho phiếu mở lại.'); end if;
  if not may(p_user, 'iqc.reopen_record', r.factory_id) then perform refuse('Bạn không có quyền đổi tiêu chuẩn của phiếu mở lại tại nhà máy này.', 'NOT_ALLOWED'); end if;
  if not editable(r.status) then perform refuse(format('Phiếu đang ở trạng thái “%s”. Hãy trả lại phiếu trước (các xác nhận của lượt hiện tại hết hiệu lực), sau đó mới đổi tiêu chuẩn.', status_name(r.status)), 'STALE'); end if;
  if r.standard_set_version_id is null then perform refuse('Phiếu chưa có tiêu chuẩn.'); end if;
  select * into f from form_version where id = r.form_version_id;
  select * into s from resolve_standard(coalesce(nullif(f.layout ->> 'standard_group', ''), 'STD02'), r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date);
  if s.state <> 'OK' then perform refuse(case s.state when 'MISSING' then 'Không có tiêu chuẩn đã phát hành nào áp dụng cho thông tin hiện tại của phiếu.' else 'Có nhiều tiêu chuẩn cùng khớp phiếu này (xung đột); hệ thống không tự chọn.' end); end if;
  if s.version_id = r.standard_set_version_id then perform refuse(format('Tiêu chuẩn %s của phiếu đang là tiêu chuẩn áp dụng. Không có gì để đổi.', version_label(s.version_id))); end if;
  new_version := s.version_id;
  mark := left(sha(jsonb_build_array(r.id, r.row_version, r.standard_set_version_id, s.version_id)), 24);
end $$;

create function qaf.apply_restandard(r qaf.iqc_record, p_new bigint) returns jsonb language plpgsql set search_path to qaf, pg_temp as $$
declare
  f form_version; v_old bigint := r.standard_set_version_id; many boolean; before jsonb := snapshot(r.id); a jsonb; b jsonb; was jsonb; now_ jsonb; k record; kept jsonb := '{}'; clear jsonb := '{}'; conds jsonb := '{}'; resets jsonb := '[]'; n integer; why text; na boolean; out_ jsonb; bad integer; typed integer; cnt integer; rows_ jsonb := '[]'; d jsonb;
begin
  select * into f from form_version where id = r.form_version_id;
  many := r.lot_schema is not null and (select count(*) > 1 from iqc_record_lot where record_id = r.id);
  if many and exists (select 1 from standard_line l join sampling_standard_version v on v.id = l.sampling_standard_version_id where l.version_id = p_new and l.sampling_method = 'SM02' and v.structure <> 'CODE_LETTER') then
    perform refuse(format('Tiêu chuẩn %s tra cỡ mẫu theo số lượng của một lô nên không dùng được cho phiếu nhiều lô.', version_label(p_new)));
  end if;
  a := stored_facts(r.id, v_old);
  select jsonb_object_agg(i.indicator_id, i.result) into was from iqc_indicator_result i where i.record_id = r.id;
  for k in select i.id, i.indicator_id, x.id as old_line, y.id as new_line, y.na_allowed from iqc_indicator_result i left join standard_line x on x.version_id = v_old and x.indicator_id = i.indicator_id left join standard_line y on y.version_id = p_new and y.indicator_id = i.indicator_id where i.record_id = r.id order by i.display_order, i.id loop
    n := coalesce((select (plan_for_line(l, r.received_qty, r.qty_uom_id)).sample_n from standard_line l where l.id = k.new_line), 0); why := differs(k.old_line, k.new_line); na := coalesce(k.na_allowed, false);
    select count(*), coalesce(jsonb_object_agg(s.sample_no, '') filter (where (why <> '' or s.state = 'NA' and not na) and s.sample_no <= n), '{}'), count(*) filter (where why <> '' or s.sample_no > n or s.state = 'NA' and not na),
           count(*) filter (where (why <> '' or s.sample_no > n or s.state = 'NA' and not na) and s.judge = 'FAIL'),
           case when why <> '' then to_jsonb(why) else to_jsonb(array_to_string(array_remove(array[max('vượt số mẫu mới') filter (where s.sample_no > n), max('tiêu chuẩn mới không cho phép N/A') filter (where s.sample_no <= n and s.state = 'NA' and not na)], null), '; ')) end
      into typed, out_, cnt, bad, d from iqc_sample_result s where s.indicator_result_id = k.id and s.state <> 'EMPTY';
    kept := kept || jsonb_build_object(k.indicator_id, jsonb_build_object('typed', typed, 'dropped', cnt, 'bad', bad, 'why', case when cnt > 0 then d else '""' end));
    if out_ <> '{}' then clear := clear || jsonb_build_object(k.indicator_id, out_); end if;
  end loop;
  for k in select c.code, coalesce(m.name, c.label) as label, question(x.id) as qa, question(y.id) as qb, t.result from conditions_of(r.id, f.layout, v_old) c join iqc_condition_result t on t.record_id = r.id and t.condition_code = c.code left join master_item m on m.id = c.par_id
             left join standard_line x on x.version_id = v_old and x.indicator_id = c.par_id left join standard_line y on y.version_id = p_new and y.indicator_id = c.par_id order by c.pos loop
    if k.result <> 'INCOMPLETE' and k.qa is distinct from k.qb then conds := conds || jsonb_build_object(k.code, ''); resets := resets || to_jsonb(condition_name(k.code)); end if;
  end loop;
  perform rebuild(r.id, null, clear, conds, null, true, true);
  if (select standard_set_version_id from iqc_record where id = r.id) is distinct from p_new then perform refuse('Tiêu chuẩn áp dụng vừa thay đổi. Hãy xem trước lại.', 'STALE'); end if;
  update iqc_conclusion set final = null, reason = null, acceptance_conditions = null, lot_total_qty = null, accepted_qty = null, rejected_qty = null, partial_scope = null, use_conditions = null, chosen_by = null, chosen_at = null, basis_sha256 = null, draft = null, confirmed_by = null
   where record_id = r.id and (final is not null or draft is not null);
  b := stored_facts(r.id, p_new);
  for k in select x.ind, i.display_order, m.name, i.result, (select count(*) from iqc_sample_result s where s.indicator_result_id = i.id and s.state = 'EMPTY') as need from (select ind::bigint from (select jsonb_object_keys(was) union select indicator_id::text from iqc_indicator_result where record_id = r.id) z(ind)) x
             join master_item m on m.id = x.ind left join iqc_indicator_result i on i.record_id = r.id and i.indicator_id = x.ind order by i.display_order nulls last, x.ind loop
    was := coalesce(was, '{}'); now_ := coalesce(kept -> k.ind::text, '{"typed": 0, "dropped": 0, "bad": 0, "why": ""}');
    select coalesce(jsonb_agg(jsonb_build_array(q.f, a -> k.ind::text ->> q.f, b -> k.ind::text ->> q.f) order by q.n), '[]') into d from unnest(array['Kiểu', 'Giới hạn', 'Đơn vị', 'Số mẫu', 'Ac/Re', 'AQL', 'Bảng lấy mẫu', 'Quy tắc', 'Phương pháp', 'Đơn vị lấy mẫu', 'N/A']) with ordinality q(f, n)
     where a ? k.ind::text and b ? k.ind::text and a -> k.ind::text ->> q.f is distinct from b -> k.ind::text ->> q.f;
    rows_ := rows_ || (now_ || jsonb_build_object('name', k.name, 'kind', case when not a ? k.ind::text and b ? k.ind::text then 'Thêm' when a ? k.ind::text and not b ? k.ind::text then 'Bỏ' when d <> '[]' then 'Đổi' else 'Giữ nguyên' end, 'diff', d, 'new', coalesce(b -> k.ind::text, '{}'),
      'kept', (now_ ->> 'typed')::integer - (now_ ->> 'dropped')::integer, 'need', k.need, 'was', coalesce(result_name(was ->> k.ind::text), '—'), 'now', coalesce(result_name(k.result), '—')));
  end loop;
  return jsonb_build_object('rows', rows_, 'conds', resets, 'before', before, 'after', snapshot(r.id), 'dropped', (select coalesce(sum((x ->> 'dropped')::integer), 0) from jsonb_array_elements(rows_) x), 'need', (select coalesce(sum((x ->> 'need')::integer), 0) from jsonb_array_elements(rows_) x),
    'head', (select coalesce(jsonb_agg(jsonb_build_array(q.f, version_rules(v_old) ->> q.f, version_rules(p_new) ->> q.f) order by q.n), '[]') from unnest(array['Hiệu lực', 'Ngày sản xuất', 'Số lô nhà sản xuất', 'Nguồn']) with ordinality q(f, n) where version_rules(v_old) ->> q.f is distinct from version_rules(p_new) ->> q.f));
end $$;

-- Xem truoc: lam that roi huy, nen nhung gi hien ra dung la nhung gi se xay ra.
create function public.qaf_restandard_preview(p_id bigint) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.reopen_record'); x record; out_ jsonb;
begin
  select * into x from open_restandard(u, p_id);
  begin
    out_ := apply_restandard(x.r, x.new_version) - 'before' - 'after';
    raise exception using errcode = 'QA001';
  exception when sqlstate 'QA001' then null;                                   -- moi thay doi o tren da huy
  end;
  return out_ || jsonb_build_object('old', version_label((x.r).standard_set_version_id), 'new', version_label(x.new_version), 'mark', x.mark);
end $$;

create function public.qaf_restandard(p_id bigint, p_reason text, p_mark text) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.reopen_record'); x record; o jsonb; v_reason text := squash(p_reason); c record; v_old text; v_new text;
begin
  if v_reason is null then perform refuse('Đổi tiêu chuẩn: bắt buộc ghi lý do.'); end if;
  select * into x from open_restandard(u, p_id);
  if p_mark is distinct from x.mark then perform refuse('Phiếu hoặc tiêu chuẩn đã thay đổi sau khi bạn xem trước. Hãy xem lại tác động rồi xác nhận.', 'STALE'); end if;
  v_old := version_label((x.r).standard_set_version_id); v_new := version_label(x.new_version);
  perform close_draft(p_id);
  o := apply_restandard(x.r, x.new_version);
  update iqc_record z set row_version = z.row_version + 1, updated_by = u, updated_at = clock_timestamp() where z.id = p_id;
  select * into c from ranges(diff(o -> 'before', o -> 'after'));
  perform audit(u, 'STANDARD_CHANGE', 'iqc_record', record_label((x.r).record_code, (x.r).revision_no), jsonb_build_object('standard', v_old) || (c.b - 'standard'), jsonb_build_object('standard', v_new, 'reason', v_reason,
    'effects', (select coalesce(jsonb_agg(format('%s: bỏ %s/%s mẫu (%s)', y ->> 'name', y ->> 'dropped', y ->> 'typed', y ->> 'why') order by n), '[]') from jsonb_array_elements(o -> 'rows') with ordinality q(y, n) where (y ->> 'dropped')::integer > 0)
      || (select coalesce(jsonb_agg((y #>> '{}') || ': chọn lại' order by n), '[]') from jsonb_array_elements(o -> 'conds') with ordinality q(y, n))) || (c.a - 'standard'));
  return record_answer(p_id) || jsonb_build_object('dropped', o -> 'dropped', 'need', o -> 'need');
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_records(jsonb)', 'qaf_my_work(jsonb)', 'qaf_choices()', 'qaf_same_lot(jsonb)', 'qaf_record(bigint)', 'qaf_record_find(text)', 'qaf_record_history(bigint)', 'qaf_restandard_preview(bigint)', 'qaf_restandard(bigint, text, text)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
