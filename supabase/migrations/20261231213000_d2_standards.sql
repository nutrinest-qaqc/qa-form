-- D3-05 phan 2: tieu chuan tren Web: bo tieu chuan, phien ban, pham vi, chi tieu, kiem tra, phat hanh, thu danh gia. Cung quy tac va cau chu voi ban LOCAL.
-- Phien ban da phat hanh khong sua: muon doi thi tao phien ban moi. Moi thay doi deu ghi nhat ky. Phieu da lap giu nguyen phien ban cua no.

-- ---------------------------------------------------------------- Pham vi
create function qaf.group_object(p_group text) returns text language sql immutable set search_path to '' as $$ select case p_group when 'STD01' then 'MAT' when 'STD02' then 'PKG' end $$;
create function qaf.group_name(p_group text) returns text language sql immutable set search_path to '' as $$
  select case p_group when 'STD01' then 'Nguyên liệu' when 'STD02' then 'Bao bì' when 'STD03' then 'Trước sản xuất' when 'STD04' then 'Trong quá trình sản xuất' when 'STD05' then 'Bán thành phẩm' when 'STD06' then 'Tiệt trùng' when 'STD07' then 'Đóng gói' when 'STD08' then 'Phòng kiểm nghiệm' when 'STD09' then 'Thành phẩm' else p_group end $$;
create function qaf.master_words(p_id bigint) returns text language sql stable set search_path to qaf, pg_temp as $$ select master_code || ' ' || name from master_item where id = p_id $$;
create function qaf.scope_where(s qaf.standard_scope) returns text language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(nullif(concat_ws('; ', 'NCC ' || master_words(s.supplier_org_id), 'NSX ' || master_words(s.manufacturer_org_id), 'Nhà máy ' || master_words(s.factory_id)), ''), 'Chung (mọi NCC/NSX/nhà máy)') || case when s.is_exception then ' — ngoại lệ được ưu tiên' else '' end $$;
create function qaf.scope_text(s qaf.standard_scope) returns text language sql stable set search_path to qaf, pg_temp as $$ select (select master_code from master_item where id = s.object_id) || ' · ' || scope_where(s) $$;
create function qaf.scope_inside(a qaf.standard_scope, b qaf.standard_scope) returns boolean language sql immutable set search_path to '' as $$   -- a nam trong b va khac b
  select (a.supplier_org_id, a.manufacturer_org_id, a.factory_id) is distinct from (b.supplier_org_id, b.manufacturer_org_id, b.factory_id) and coalesce(b.supplier_org_id = a.supplier_org_id, b.supplier_org_id is null)
    and coalesce(b.manufacturer_org_id = a.manufacturer_org_id, b.manufacturer_org_id is null) and coalesce(b.factory_id = a.factory_id, b.factory_id is null) $$;
create function qaf.scope_meets(a qaf.standard_scope, b qaf.standard_scope) returns boolean language sql immutable set search_path to '' as $$   -- mot lan kiem tra co the khop ca hai
  select coalesce(a.supplier_org_id = b.supplier_org_id, true) and coalesce(a.manufacturer_org_id = b.manufacturer_org_id, true) and coalesce(a.factory_id = b.factory_id, true) $$;
create function qaf.std_choices(p_types text[], p_role text default null) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.master_code || ' — ' || m.name) order by m.type_prefix, m.master_code), '[]') from master_item m where m.type_prefix = any(p_types) and m.status = 'ACTIVE' and (p_role is null or m.attrs ->> 'org_role' in (p_role, 'BOTH')) $$;
create function qaf.scope_choices(p_group text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('object', std_choices(case when p_group is null then array['MAT', 'PKG'] else array[group_object(p_group)] end), 'supplier', std_choices(array['ORG'], 'SUPPLIER'), 'manufacturer', std_choices(array['ORG'], 'MANUFACTURER'), 'factory', std_choices(array['FAC'])) $$;
-- p: {object, supplier, manufacturer, factory: ma danh muc, exception}
create function qaf.scope_input(p_group text, p jsonb) returns qaf.standard_scope language plpgsql stable set search_path to qaf, pg_temp as $$
declare s standard_scope; m master_item; k record;
begin
  select * into m from master_item where master_code = strip(p ->> 'object');
  if m.id is null or m.type_prefix is distinct from group_object(p_group) or m.status <> 'ACTIVE' then perform refuse(format('Nhóm %s chỉ áp dụng cho đối tượng loại %s đang sử dụng.', p_group, group_object(p_group))); end if;
  s.object_id := m.id;
  for k in select * from (values ('supplier', 'ORG', 'SUPPLIER'), ('manufacturer', 'ORG', 'MANUFACTURER'), ('factory', 'FAC', null)) x(f, t, r) loop
    continue when strip(p ->> k.f) is null;
    select * into m from master_item where master_code = strip(p ->> k.f);
    if m.id is null or m.type_prefix <> k.t or m.status <> 'ACTIVE' or k.r is not null and (m.attrs ->> 'org_role' in (k.r, 'BOTH')) is not true then perform refuse(format('%s không phù hợp với vai trò đã chọn.', coalesce(m.master_code, strip(p ->> k.f)))); end if;
    if k.f = 'supplier' then s.supplier_org_id := m.id; elsif k.f = 'manufacturer' then s.manufacturer_org_id := m.id; else s.factory_id := m.id; end if;
  end loop;
  s.is_exception := coalesce((p ->> 'exception')::boolean, false);
  if s.is_exception and num_nonnulls(s.supplier_org_id, s.manufacturer_org_id, s.factory_id) = 0 then perform refuse('Ngoại lệ được ưu tiên phải gắn với nhà cung cấp, nhà sản xuất hoặc nhà máy cụ thể.'); end if;
  return s;
end $$;
create function qaf.std_touch(p_id bigint, p_user integer) returns void language sql set search_path to qaf, pg_temp as $$
  update standard_set_version set contributors = case when contributors @> to_jsonb(p_user) then contributors else contributors || to_jsonb(p_user) end, row_version = row_version + 1, updated_at = clock_timestamp() where id = p_id $$;
create function qaf.scope_add(p_user integer, p_version bigint, s qaf.standard_scope) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  if exists (select 1 from standard_scope x where x.version_id = p_version and (x.object_id, x.supplier_org_id, x.manufacturer_org_id, x.factory_id) is not distinct from (s.object_id, s.supplier_org_id, s.manufacturer_org_id, s.factory_id)) then perform refuse('Phạm vi này đã được khai báo.'); end if;
  insert into standard_scope (version_id, object_id, supplier_org_id, manufacturer_org_id, factory_id, is_exception, released) values (p_version, s.object_id, s.supplier_org_id, s.manufacturer_org_id, s.factory_id, s.is_exception, false);
  perform std_touch(p_version, p_user);
  perform audit(p_user, 'CREATE', 'standard_scope', version_label(p_version), null, jsonb_build_object('scope', scope_text(s)));
end $$;

-- ---------------------------------------------------------------- Kiem tra mot chi tieu
create function qaf.std_values(l qaf.standard_line) returns table (pos integer, key text, label text, v numeric) language sql immutable set search_path to '' as $$
  select x.p, x.k, x.t, x.v from (values (1, 'nominal', 'giá trị chuẩn', l.nominal), (2, 'tol_minus', 'dung sai (−)', l.tol_minus), (3, 'tol_plus', 'dung sai (+)', l.tol_plus), (4, 'limit_min', 'giới hạn dưới', l.limit_min), (5, 'limit_max', 'giới hạn trên', l.limit_max), (6, 'exact_value', 'giá trị chính xác', l.exact_value)) x(p, k, t, v) $$;
create function qaf.std_needs(p_type text) returns text[] language sql immutable set search_path to '' as $$
  select case p_type when 'RANGE_NOMINAL' then array['nominal', 'tol_minus', 'tol_plus'] when 'RANGE_MINMAX' then array['limit_min', 'limit_max'] when 'MIN_ONLY' then array['limit_min'] when 'MAX_ONLY' then array['limit_max'] when 'EXACT' then array['exact_value'] else '{}' end $$;
-- p_release: ca nhung dieu chi can khi phat hanh
create function qaf.line_problems(l qaf.standard_line, p_release boolean) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare p text[] := '{}'; ct text := l.condition_type; t text; v sampling_standard_version; lo boolean := coalesce(l.lower_inclusive, l.limit_inclusive); hi boolean := coalesce(l.upper_inclusive, l.limit_inclusive); k record;
begin
  if cardinality(std_needs(ct)) > 0 then
    if l.result_type <> 'NUMERIC' then p := p || 'Loại tiêu chuẩn số đo cần kiểu kết quả “Số đo”.'::text; end if;
    if l.uom_id is null then p := p || 'Chỉ tiêu số đo cần đơn vị đo.'::text; end if;
    select string_agg(x.label, ', ' order by x.pos) into t from std_values(l) x where x.key = any(std_needs(ct)) and x.v is null;
    if t is not null then p := p || format('Thiếu %s (hệ thống không tự giả định giới hạn).', t);
    elsif ct = 'RANGE_MINMAX' and l.limit_min > l.limit_max then p := p || format('Giới hạn dưới %s lớn hơn giới hạn trên %s.', num(l.limit_min), num(l.limit_max));
    elsif not (lo and hi) and (ct = 'EXACT' or ct = 'RANGE_MINMAX' and l.limit_min = l.limit_max or ct = 'RANGE_NOMINAL' and l.tol_minus + l.tol_plus = 0) then p := p || 'Khoảng giới hạn rỗng: không gồm giá trị giới hạn thì không giá trị nào đạt được.'::text; end if;
    if ct = 'RANGE_NOMINAL' and (l.tol_minus < 0 or l.tol_plus < 0) then p := p || 'Dung sai phải ≥ 0.'::text; end if;
    select string_agg(x.label, ', ' order by x.pos) into t from std_values(l) x where x.key = any(std_needs(ct)) and scale(trim_scale(x.v)) > l.display_decimals;
    if t is not null then p := p || format('Số chữ số hiển thị (%s) ít hơn số chữ số của %s.', l.display_decimals, t); end if;
  else
    if l.result_type <> 'PASS_FAIL' then p := p || 'Loại tiêu chuẩn này cần kiểu kết quả “Đạt/Không đạt”.'::text; end if;
    if ct in ('QUALITATIVE', 'FUNCTIONAL', 'CONDITION_LOT') and strip(l.criterion_text) is null then p := p || 'Bắt buộc có nội dung tiêu chuẩn (chép từ nguồn).'::text; end if;
    if ct = 'REFERENCE_SAMPLE' and strip(l.reference_sample_ref) is null then p := p || 'So mẫu chuẩn: bắt buộc ghi tham chiếu mẫu chuẩn dạng chữ.'::text; end if;
  end if;
  if ct = 'CONDITION_LOT' then
    if l.sampling_method <> 'NONE' then p := p || 'Điều kiện mức lô không dùng kế hoạch lấy mẫu.'::text; end if;
    return p;
  end if;
  select * into v from sampling_standard_version where id = l.sampling_standard_version_id;
  if l.sampling_method = 'NONE' then p := p || 'Chưa chọn phương thức lấy mẫu.'::text;
  elsif l.sampling_method = 'SM01' and v.id is null then
    if coalesce(l.fixed_n, 0) < 1 then p := p || 'Chưa khai báo số mẫu cố định.'::text; end if;
    if l.accept_rule is null then p := p || 'Chưa chọn quy tắc chấp nhận.'::text;
    elsif l.accept_rule = 'COUNT' then
      if l.fixed_ac is null or l.fixed_re is null then p := p || 'Quy tắc đếm mẫu không đạt cần Ac và Re.'::text;
      elsif l.fixed_re <> l.fixed_ac + 1 then p := p || 'Lấy mẫu một lần cần Re = Ac + 1, để mọi số mẫu không đạt đều có kết luận.'::text;
      elsif l.fixed_ac >= l.fixed_n then p := p || 'Ac phải nhỏ hơn số mẫu.'::text; end if;
    end if;
  elsif l.sampling_method = 'SM02' and (v.id is null or v.structure = 'CODE_LETTER') and p_release then
    select * into k from aql_lookup(v.id, l.code_letter::text, l.aql);
    if k.error <> '' then p := p || k.error;
    elsif l.sampling_lookup is distinct from aql_basis(v.id, l.code_letter::text, l.aql) then p := p || 'Kết quả tra AQL đã lưu không khớp bảng. Hãy mở và lưu lại chỉ tiêu.'::text; end if;
  end if;
  if l.count_method <> 'NONCONFORMING_UNITS' then p := p || 'Quy tắc đếm được phê duyệt hiện nay chỉ là đếm số đơn vị không phù hợp.'::text; end if;
  if p_release then
    if v.structure <> 'CODE_LETTER' then p := p || format('Kế hoạch %s là dạng cũ, không dùng cho phiên bản mới. Hãy mở chỉ tiêu và khai báo SM01 hoặc SM02 (mã cỡ mẫu, mức AQL) theo tiêu chuẩn nguồn.', plan_label(v.id));
    elsif v.status <> 'APPROVED' then p := p || format('Kế hoạch lấy mẫu %s chưa phát hành hoặc đã thu hồi.', plan_label(v.id)); end if;
    p := p || array(select x.w || ' ' || m.master_code || ' không còn được sử dụng.' from (values (1, 'Chỉ tiêu', l.indicator_id), (2, 'Đơn vị', l.uom_id), (3, 'Đơn vị lấy mẫu', l.sample_uom_id)) x(n, w, id) join master_item m on m.id = x.id where m.status <> 'ACTIVE' order by x.n);
  end if;
  return p;
end $$;
-- Dau chua xac minh cham den ke hoach cua chi tieu. p_whole: ke ca dau cho ca bo bang.
create function qaf.line_marks(l qaf.standard_line, p_whole boolean) returns table (id bigint, t text) language sql stable set search_path to qaf, pg_temp as $$
  select m.id, mark_text(m) from sampling_source_mark m where l.sampling_method = 'SM02' and m.ss_version_id = l.sampling_standard_version_id
     and case when m.letter is null then p_whole else m.aql = l.aql and case when jsonb_typeof(l.sampling_lookup -> 'path') = 'array' and l.sampling_lookup -> 'path' <> '[]' then l.sampling_lookup -> 'path' ? m.letter::text else m.letter = l.code_letter end end order by m.id $$;
create function qaf.std_facts(l qaf.standard_line) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('order', l.display_order, 'type', l.condition_type, 'criterion', limits_text(l), 'unit', (select master_code from master_item where id = l.uom_id), 'operators', jsonb_build_array(case when coalesce(l.lower_inclusive, l.limit_inclusive) then '>=' else '>' end, case when coalesce(l.upper_inclusive, l.limit_inclusive) then '<=' else '<' end),
    'decimals', l.display_decimals, 'method', l.method_text, 'sampling', sampling_text(l), 'sample_unit', sample_unit_text(l), 'na_allowed', l.na_allowed, 'required', l.required_for_approval, 'note', l.note) $$;
create function qaf.std_version_facts(v qaf.standard_set_version) returns jsonb language sql stable set search_path to '' as $$
  select jsonb_build_object('version', v.version_label, 'valid_from', v.valid_from, 'valid_to', v.valid_to, 'source', v.source_reference, 'basis', v.exception_basis, 'lot_eval_mode', v.lot_eval_mode, 'nsx_rule', v.nsx_rule, 'mfr_lot_rule', v.mfr_lot_rule, 'note', v.note) $$;

-- ---------------------------------------------------------------- Kiem tra ca phien ban truoc khi phat hanh
create function qaf.periods_meet(a1 date, a2 date, b1 date, b2 date) returns boolean language sql immutable set search_path to '' as $$ select (a2 is null or b1 <= a2) and (b2 is null or a1 <= b2) $$;
create function qaf.previous_versions(v qaf.standard_set_version) returns bigint[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select o.id from standard_set_version o where o.standard_set_id = v.standard_set_id and o.status = 'APPROVED' and o.id <> v.id and periods_meet(o.valid_from, o.valid_to, v.valid_from, v.valid_to) and o.valid_from < v.valid_from order by o.id) $$;
create function qaf.std_review(v qaf.standard_set_version, out problems text[], out warnings text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare s standard_scope; o standard_scope; l standard_line; nm text; t text; a text[]; w sampling_standard_version; k record; prev bigint[] := previous_versions(v); real boolean := is_real();
begin
  problems := '{}'; warnings := '{}';
  if not exists (select 1 from standard_scope where version_id = v.id) then problems := problems || 'Chưa chọn đối tượng áp dụng.'::text; end if;
  if not exists (select 1 from standard_line where version_id = v.id) then problems := problems || 'Chưa có chỉ tiêu nào.'::text; end if;
  if strip(v.exception_basis) is null and exists (select 1 from standard_scope where version_id = v.id and num_nonnulls(supplier_org_id, manufacturer_org_id, factory_id) > 0) then problems := problems || 'Phạm vi riêng cho nhà cung cấp, nhà sản xuất hoặc nhà máy: bắt buộc ghi căn cứ ở phần thông tin phiên bản.'::text; end if;
  problems := problems || array(select m.master_code || ' ' || m.name || ' không còn được sử dụng.' from standard_scope z cross join lateral (values (1, z.object_id), (2, z.supplier_org_id), (3, z.manufacturer_org_id), (4, z.factory_id)) y(n, id) join master_item m on m.id = y.id where z.version_id = v.id and m.status <> 'ACTIVE' order by z.id, y.n);
  for l in select * from standard_line where version_id = v.id order by display_order, id loop
    select name into nm from master_item where id = l.indicator_id;
    problems := problems || array(select nm || ': ' || x from unnest(line_problems(l, true)) with ordinality z(x, n) order by z.n);
    select * into w from sampling_standard_version where id = l.sampling_standard_version_id;
    if w.id is not null and not (w.valid_from <= v.valid_from and (w.valid_to is null or coalesce(v.valid_to <= w.valid_to, false))) then warnings := warnings || format('%s: hiệu lực của kế hoạch %s không phủ hết hiệu lực của tiêu chuẩn.', nm, plan_label(w.id)); end if;
    select x.version_id, u.name into k from standard_line x join standard_set_version y on y.id = x.version_id and y.status = 'APPROVED' join master_item u on u.id = x.uom_id
     where l.uom_id is not null and x.indicator_id = l.indicator_id and x.uom_id <> l.uom_id and exists (select 1 from standard_scope p join standard_scope q on q.version_id = v.id and q.object_id = p.object_id where p.version_id = x.version_id) order by x.display_order, x.id limit 1;
    if found then warnings := warnings || format('%s: %s đang dùng đơn vị %s, bản này dùng %s. Hệ thống không tự quy đổi.', nm, version_label(k.version_id), k.name, (select name from master_item where id = l.uom_id)); end if;
  end loop;
  a := array(select m.name from standard_line x join master_item m on m.id = x.indicator_id where x.version_id = v.id and x.condition_type <> 'CONDITION_LOT' and x.sample_uom_id is null order by x.display_order, x.id);
  if cardinality(a) > 0 then
    t := format('%s chỉ tiêu chưa khai báo đơn vị lấy mẫu (%s): phiếu sẽ không so sánh được số lượng lô với số mẫu.', cardinality(a), names_of(a, 4));
    if real then problems := problems || t; else warnings := warnings || t; end if;
  end if;
  if v.mfr_lot_rule is null then warnings := warnings || 'Chưa khai báo số lô nhà sản xuất là bắt buộc hay tùy chọn: phiếu sẽ không bắt buộc nhập.'::text; end if;
  a := array(select 'Bảng AQL chưa xác minh với nguồn: ' || z.t from (select m.t, min(x.display_order * 1000000000000::numeric + x.id) as g, min(m.id) as i from standard_line x cross join lateral line_marks(x, true) m where x.version_id = v.id group by m.t) z order by z.g, z.i);
  if real then problems := problems || a; else warnings := warnings || a; end if;
  if exists (select 1 from standard_line where version_id = v.id) and not exists (select 1 from standard_line where version_id = v.id and required_for_approval) then warnings := warnings || 'Không có chỉ tiêu nào ở mức độ bắt buộc.'::text; end if;
  for s in select * from standard_scope where version_id = v.id order by id loop
    for o in select x.* from standard_scope x join standard_set_version y on y.id = x.version_id where x.object_id = s.object_id and x.released and x.version_id <> v.id and x.version_id <> all(prev) and periods_meet(y.valid_from, y.valid_to, v.valid_from, v.valid_to) order by x.id loop
      continue when not scope_meets(s, o);
      t := format('%s (%s)', version_label(o.version_id), scope_where(o));
      if (s.supplier_org_id, s.manufacturer_org_id, s.factory_id) is not distinct from (o.supplier_org_id, o.manufacturer_org_id, o.factory_id) then problems := problems || format('Trùng phạm vi và hiệu lực với %s.', t);
      elsif s.is_exception and scope_inside(s, o) or o.is_exception and scope_inside(o, s) then warnings := warnings || format('Cùng áp dụng với %s: bản được khai báo là ngoại lệ sẽ được chọn trong phạm vi riêng của nó.', t);
      else warnings := warnings || format('Sẽ xung đột với %s khi một lô khớp cả hai phạm vi; phiếu khi đó không phê duyệt chính thức được.', t); end if;
    end loop;
  end loop;
end $$;
-- Doi tuong khong con tieu chuan phat hanh nao khac khi ban nay ket thuc hoac thu hoi
create function qaf.left_alone(p_version bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.name) order by z.n), '[]') from (select object_id, min(id) as n from standard_scope where version_id = p_version group by object_id) z join master_item m on m.id = z.object_id
   where not exists (select 1 from standard_scope x where x.released and x.object_id = z.object_id and x.version_id <> p_version and (x.valid_to is null or x.valid_to >= today())) $$;
create function qaf.earlier_line(l qaf.standard_line) returns qaf.standard_line language sql stable set search_path to qaf, pg_temp as $$
  select x from standard_line x join standard_set_version v on v.id = x.version_id where x.indicator_id = l.indicator_id and v.standard_set_id = (select standard_set_id from standard_set_version where id = l.version_id) and v.id < l.version_id and v.status <> 'RETIRED' order by v.id desc limit 1 $$;

-- Nhung gi nguoi doc sau nay can de biet da phat hanh gi, ke ca khi danh muc doi ten.
create function qaf.std_snapshot(v qaf.standard_set_version) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare j jsonb;
begin
  select jsonb_build_object('schema', 'standard_release.v1', 'set', jsonb_build_object('code', s.code, 'name', s.name, 'group', s.group_code), 'rule_version', 'RULES-ONL-1') || std_version_facts(v) into j from standard_set s where s.id = v.standard_set_id;
  j := j || jsonb_build_object(
    'plans', (select coalesce(jsonb_object_agg(plan_label(p.id), jsonb_build_object('name', q.name, 'method', q.method, 'source', p.source_reference, 'handling', p.handling, 'source_version', p.source_version, 'mode', p.inspection_mode)), '{}') from sampling_standard_version p join sampling_standard q on q.id = p.sampling_standard_id where p.id in (select sampling_standard_version_id from standard_line where version_id = v.id)),
    'lines', (select coalesce(jsonb_agg(std_facts(l) || jsonb_build_object('indicator', jsonb_build_object('code', i.master_code, 'name', i.name), 'unit', case when u.id is not null then jsonb_build_object('code', u.master_code, 'name', u.name, 'symbol', u.attrs ->> 'symbol') end, 'values', (select coalesce(jsonb_object_agg(x.key, num(x.v)), '{}') from std_values(l) x where x.v is not null),
        'result_type', l.result_type, 'count_method', l.count_method, 'sampling_method', l.sampling_method, 'accept_rule', l.accept_rule, 'fixed', case when l.accept_rule is not null then jsonb_build_array(l.fixed_n, l.fixed_ac, l.fixed_re) end, 'lookup', l.sampling_lookup, 'plan', plan_label(l.sampling_standard_version_id), 'plan_rows', '[]'::jsonb) order by l.display_order, l.id), '[]')
      from standard_line l join master_item i on i.id = l.indicator_id left join master_item u on u.id = l.uom_id where l.version_id = v.id),
    'scopes', (select coalesce(jsonb_agg(jsonb_build_object('exception', s.is_exception) || (select jsonb_object_agg(y.k, case when m.id is not null then jsonb_build_object('code', m.master_code, 'name', m.name) end) from (values ('object', s.object_id), ('supplier', s.supplier_org_id), ('manufacturer', s.manufacturer_org_id), ('factory', s.factory_id)) y(k, id) left join master_item m on m.id = y.id) order by s.id), '[]') from standard_scope s where s.version_id = v.id));
  return j || jsonb_build_object('sha256', sha(j));
end $$;
create function qaf.renamed_since(p_snapshot jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(format('%s: “%s” → “%s”', m.master_code, z.name, m.name) order by m.master_code), '[]') from (select distinct y ->> 'code' as code, y ->> 'name' as name from jsonb_array_elements(p_snapshot -> 'lines') x cross join lateral (values (x -> 'indicator'), (x -> 'unit')) w(y) where jsonb_typeof(y) = 'object') z join master_item m on m.master_code = z.code where m.name <> z.name $$;

-- ---------------------------------------------------------------- Danh sach
create function public.qaf_standards(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_standardset'); q text := strip(p ->> 'q'); obj text := strip(p ->> 'obj'); org text := strip(p ->> 'org'); ver text := strip(p ->> 'ver'); fac text := strip(p ->> 'factory'); v_show text := std_show(p); v_page integer := greatest(coalesce((p ->> 'page')::integer, 1), 1); ids bigint[]; h integer;
begin
  with a as (select v.id, s.code, in_use(v.status, v.valid_to) as now from standard_set_version v join standard_set s on s.id = v.standard_set_id
     where (q is null or has(s.code, q) or has_plain(s.name, q) or has_plain(s.description, q) or has_plain(v.source_reference, q)) and (coalesce(p ->> 'group', '') = '' or s.group_code = p ->> 'group')
       and (obj is null or exists (select 1 from standard_scope x join master_item m on m.id = x.object_id where x.version_id = v.id and (has(m.master_code, obj) or has_plain(m.name, obj))))
       and (org is null or exists (select 1 from standard_scope x join master_item m on m.id in (x.supplier_org_id, x.manufacturer_org_id) where x.version_id = v.id and (has(m.master_code, org) or has_plain(m.name, org))))
       and (fac is null or exists (select 1 from standard_scope x left join master_item m on m.id = x.factory_id where x.version_id = v.id and (x.factory_id is null or m.master_code = fac)))
       and (ver is null or has(v.version_label, ver)) and (coalesce(p ->> 'status', '') not in ('DRAFT', 'REVIEW', 'APPROVED', 'SUPERSEDED', 'RETIRED') or v.status = p ->> 'status')
       and case p ->> 'period' when 'CURRENT' then v.status = 'APPROVED' and v.valid_from <= today() and (v.valid_to is null or v.valid_to >= today()) when 'UPCOMING' then v.status = 'APPROVED' and v.valid_from > today() when 'ENDED' then v.status = 'APPROVED' and v.valid_to < today() else true end)
  select array_agg(a.id order by a.code, a.id desc) filter (where v_show = 'all' or (v_show = '') = a.now), count(*) filter (where v_show = '' and not a.now) into ids, h from a;
  return jsonb_build_object('total', coalesce(cardinality(ids), 0), 'page', v_page, 'limit', 25, 'show', v_show, 'hidden', h, 'can_add', has_perm(u, 'standards.add_standardset'),
    'factories', (select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.type_prefix = 'FAC'),
    'rows', (select coalesce(jsonb_agg(version_words(v) || jsonb_build_object('group', s.group_code, 'group_name', group_name(s.group_code),
        'objects', (select coalesce(jsonb_agg(z.t order by z.n), '[]') from (select master_words(x.object_id) as t, min(x.id) as n from standard_scope x where x.version_id = v.id group by 1) z), 'scopes', (select coalesce(jsonb_agg(z.t order by z.n), '[]') from (select scope_where(x) as t, min(x.id) as n from standard_scope x where x.version_id = v.id group by 1) z)) order by y.n), '[]')
      from unnest(ids[(v_page - 1) * 25 + 1 : v_page * 25]) with ordinality y(id, n) join standard_set_version v on v.id = y.id join standard_set s on s.id = v.standard_set_id));
end $$;

-- ---------------------------------------------------------------- Mot phien ban
create function public.qaf_standard(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_standardset'); v standard_set_version; s standard_set; c record; w boolean := has_perm(u, 'standards.change_standardsetversion'); a boolean := has_perm(u, 'standards.approve_standard'); v_open boolean; mine boolean; clean boolean; edit boolean;
begin
  select * into v from standard_set_version where id = p_id;
  if v.id is null then perform refuse('Không tìm thấy phiên bản tiêu chuẩn này.', 'NOT_FOUND'); end if;
  select * into s from standard_set where id = v.standard_set_id;
  v_open := v.status in ('DRAFT', 'REVIEW'); mine := v.contributors @> to_jsonb(u) or v.created_by = u; edit := w and v.status = 'DRAFT';
  if v_open then select * into c from std_review(v); else select '{}'::text[] as problems, '{}'::text[] as warnings into c; end if;
  clean := cardinality(c.problems) = 0;
  return version_words(v) || jsonb_build_object('set', s.id, 'label', version_label(v.id), 'group', s.group_code, 'group_name', group_name(s.group_code), 'description', s.description, 'source', v.source_reference, 'basis', v.exception_basis, 'note', v.note, 'nsx_rule', v.nsx_rule, 'mfr_lot_rule', v.mfr_lot_rule, 'lot_eval_mode', v.lot_eval_mode,
      'row_version', v.row_version, 'author', username(v.created_by), 'approver', username(v.approved_by), 'approved_at', v.approved_at, 'problems', to_jsonb(c.problems), 'warnings', to_jsonb(c.warnings), 'open', v_open,
      'scopes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'object', master_words(x.object_id), 'where', scope_where(x)) order by x.id), '[]') from standard_scope x where x.version_id = v.id),
      'choices', case when edit then scope_choices(s.group_code) end,
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'code', i.master_code, 'name', i.name, 'type', l.condition_type, 'result', l.result_type, 'limits', limits_text(l), 'unit', unit_name(l.uom_id), 'reference', case when l.condition_type = 'REFERENCE_SAMPLE' and l.criterion_text <> '' then l.reference_sample_ref end, 'required', l.required_for_approval, 'na', l.na_allowed, 'note', l.note, 'method', l.method_text,
          'sampling', sampling_text(l), 'counts', l.condition_type <> 'CONDITION_LOT' and l.accept_rule is distinct from 'ALL' and l.sampling_method <> 'NONE', 'sample_unit', sample_unit_text(l), 'lot', l.condition_type = 'CONDITION_LOT', 'marks', (select coalesce(jsonb_agg(m.t order by m.id), '[]') from line_marks(l, false) m), 'problems', case when v_open then to_jsonb(line_problems(l, true)) else '[]' end,
          'earlier', case when v_open and l.sampling_method = 'NONE' and l.condition_type <> 'CONDITION_LOT' then (select jsonb_build_array(o.version_label, sampling_text(e)) from earlier_line(l) e join standard_set_version o on o.id = e.version_id) end) order by l.display_order, l.id), '[]') from standard_line l join master_item i on i.id = l.indicator_id where l.version_id = v.id),
      'versions', (select jsonb_agg(jsonb_build_object('id', x.id, 'version', x.version_label, 'from', x.valid_from, 'to', x.valid_to, 'status', x.status, 'status_name', sv_name(x.status), 'author', username(x.created_by), 'approver', username(x.approved_by)) order by x.id desc) from standard_set_version x where x.standard_set_id = s.id),
      'previous', case when v.status = 'REVIEW' then links_to(previous_versions(v)) else '[]' end, 'alone', case when v.status = 'APPROVED' and a then left_alone(v.id) else '[]' end,
      'snapshot', case when v.release_snapshot is not null then jsonb_build_object('rule', v.release_snapshot -> 'rule_version', 'sha', v.release_snapshot -> 'sha256', 'renamed', renamed_since(v.release_snapshot)) end,
      'can', jsonb_build_object('edit', edit, 'submit', edit and clean, 'approve', a and v.status = 'REVIEW' and not mine and clean, 'self_block', a and v.status = 'REVIEW' and mine, 'return', v.status = 'REVIEW' and (a or w), 'end', v.status = 'APPROVED' and a, 'retire', v.status = 'DRAFT' and (a or w), 'name', has_perm(u, 'standards.change_standardset'),
        'clone', has_perm(u, 'standards.add_standardsetversion') and not exists (select 1 from standard_set_version x where x.standard_set_id = s.id and x.status in ('DRAFT', 'REVIEW')), 'copy', has_perm(u, 'standards.add_standardset') and v.status <> 'RETIRED'),
      'history', std_history(array['standard_set_version', 'standard_scope', 'standard_line'], array(select version_label(v.id) union all select version_label(v.id) || '/' || i.master_code from standard_line l join master_item i on i.id = l.indicator_id where l.version_id = v.id)));
end $$;

-- ---------------------------------------------------------------- Tao, sua bo tieu chuan va phien ban
-- p: {} bo moi, kem {copy: phien ban mau}; {set, clone} phien ban moi; {id} sua ban Nhap; {name: bo} ten va mo ta
create function qaf.std_source(p_set bigint, p_clone text) returns qaf.standard_set_version language sql stable set search_path to qaf, pg_temp as $$
  select v from standard_set_version v where v.standard_set_id = p_set and case when p_clone ~ '^[0-9]+$' then v.id::text = p_clone else v.status <> 'RETIRED' end order by v.id desc limit 1 $$;
create function qaf.std_model(p_copy text) returns qaf.standard_set_version language plpgsql stable set search_path to qaf, pg_temp as $$
declare v standard_set_version;
begin
  if p_copy is null then return null; end if;
  select * into v from standard_set_version where id::text = p_copy;
  if v.id is null then perform refuse('Không tìm thấy phiên bản tiêu chuẩn này.', 'NOT_FOUND'); end if;
  if v.status = 'RETIRED' then perform refuse(format('%s đã ngừng sử dụng nên không dùng làm mẫu. Muốn dùng lại nội dung, hãy tạo phiên bản mới từ trang của phiên bản đó.', version_label(v.id))); end if;
  return v;
end $$;
create function public.qaf_standard_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer; v standard_set_version; s standard_set; j jsonb;
begin
  if p ? 'name' then
    u := need('standards.change_standardset');
    select * into s from standard_set where id = (p ->> 'name')::bigint;
    if s.id is null then perform refuse('Không tìm thấy bộ tiêu chuẩn này.', 'NOT_FOUND'); end if;
    return jsonb_build_object('mode', 'name', 'title', 'Tên và mô tả của ' || s.code, 'back', (select max(id) from standard_set_version where standard_set_id = s.id), 'values', jsonb_build_object('name', s.name, 'description', s.description));
  elsif p ? 'id' then
    u := need('standards.change_standardsetversion');
    select * into v from standard_set_version where id = (p ->> 'id')::bigint;
    if v.id is null then perform refuse('Không tìm thấy phiên bản tiêu chuẩn này.', 'NOT_FOUND'); end if;
    if v.status <> 'DRAFT' then perform refuse('Chỉ sửa được phiên bản Nháp. Hãy tạo phiên bản mới.', 'STALE'); end if;
    return jsonb_build_object('mode', 'edit', 'title', 'Thông tin phiên bản ' || version_label(v.id), 'back', v.id, 'row_version', v.row_version, 'values', jsonb_build_object('version_label', v.version_label, 'valid_from', v.valid_from, 'valid_to', v.valid_to, 'source_reference', v.source_reference, 'exception_basis', v.exception_basis, 'nsx_rule', coalesce(v.nsx_rule, 'REQUIRED'), 'mfr_lot_rule', v.mfr_lot_rule, 'lot_eval_mode', v.lot_eval_mode, 'note', v.note));
  elsif p ? 'set' then
    u := need('standards.add_standardsetversion');
    select * into s from standard_set where id = (p ->> 'set')::bigint;
    if s.id is null then perform refuse('Không tìm thấy bộ tiêu chuẩn này.', 'NOT_FOUND'); end if;
    v := std_source(s.id, p ->> 'clone');
    return jsonb_build_object('mode', 'version', 'title', 'Phiên bản mới của ' || s.code || coalesce(' (sao chép từ ' || v.version_label || ')', ''), 'back', coalesce(v.id, (select max(id) from standard_set_version where standard_set_id = s.id)), 'clone', v.id, 'values', jsonb_build_object('version_label', next_label(array(select x.version_label::text from standard_set_version x where x.standard_set_id = s.id)), 'valid_from', today(), 'nsx_rule', 'REQUIRED')
      || case when v.id is not null then jsonb_build_object('source_reference', v.source_reference, 'exception_basis', v.exception_basis, 'lot_eval_mode', v.lot_eval_mode, 'nsx_rule', v.nsx_rule, 'mfr_lot_rule', v.mfr_lot_rule) else '{}' end);
  end if;
  u := need('standards.add_standardset');
  v := std_model(strip(p ->> 'copy'));
  select group_code into j from (select to_jsonb(group_code) as group_code from standard_set where id = v.standard_set_id) z;
  return jsonb_build_object('mode', 'new', 'title', 'Tạo bộ tiêu chuẩn' || coalesce(' từ ' || version_label(v.id), ''), 'copy', v.id, 'groups', jsonb_build_array(jsonb_build_array('STD01', 'STD01 Nguyên liệu'), jsonb_build_array('STD02', 'STD02 Bao bì')), 'choices', scope_choices(null) || jsonb_build_object('STD01', std_choices(array['MAT']), 'STD02', std_choices(array['PKG'])),
    'values', jsonb_build_object('version_label', 'V1', 'valid_from', today(), 'nsx_rule', 'REQUIRED') || case when v.id is not null then jsonb_build_object('group', j, 'source_reference', v.source_reference) else '{}' end);
end $$;

-- Ban sao cua chi tieu: y nghia gioi han giu nguyen; ke hoach dang cu khong bao gio duoc chep (UP05).
create function qaf.copy_lines(p_from bigint, p_to bigint) returns integer language plpgsql set search_path to qaf, pg_temp as $$
declare l standard_line; e sampling_plan_entry; n integer := 0;
begin
  for l in select * from standard_line where version_id = p_from order by display_order, id loop
    l.lower_inclusive := coalesce(l.lower_inclusive, l.limit_inclusive); l.upper_inclusive := coalesce(l.upper_inclusive, l.limit_inclusive);
    if exists (select 1 from sampling_standard_version where id = l.sampling_standard_version_id and structure <> 'CODE_LETTER') then
      e := null;
      if l.sampling_method = 'SM01' then select * into e from sampling_plan_entry where ss_version_id = l.sampling_standard_version_id order by inspection_level, severity, aql, lot_min limit 1; end if;
      l.sampling_standard_version_id := null; l.aql := null; l.inspection_level := 'II'; l.severity := 'NORMAL'; l.sampling_lookup := null;
      if e.id is not null then l.fixed_n := e.sample_n; l.fixed_ac := e.ac; l.fixed_re := e.re; l.accept_rule := 'COUNT'; else l.sampling_method := 'NONE'; end if;
    end if;
    l.id := nextval(pg_get_serial_sequence('qaf.standard_line', 'id')); l.version_id := p_to; n := n + 1;
    insert into standard_line select (l).*;
  end loop;
  return n;
end $$;
create function qaf.version_add(p_user integer, p_set bigint, d jsonb, p_from bigint, p_scopes boolean) returns bigint language plpgsql set search_path to qaf, pg_temp as $$
declare v standard_set_version; t text;
begin
  select version_label into t from standard_set_version where standard_set_id = p_set and status in ('DRAFT', 'REVIEW') limit 1;
  if t is not null then perform refuse(format('Bộ này đang có phiên bản %s chưa phát hành. Hãy hoàn tất phiên bản đó trước.', t)); end if;
  insert into standard_set_version (standard_set_id, version_label, valid_from, valid_to, source_reference, exception_basis, note, lot_eval_mode, nsx_rule, mfr_lot_rule, contributors, created_by)
    values (p_set, d ->> 'version_label', (d ->> 'valid_from')::date, (d ->> 'valid_to')::date, d ->> 'source_reference', d ->> 'exception_basis', d ->> 'note', d ->> 'lot_eval_mode', d ->> 'nsx_rule', d ->> 'mfr_lot_rule', jsonb_build_array(p_user), p_user) returning * into v;
  if p_from is not null then
    perform copy_lines(p_from, v.id);
    if p_scopes then insert into standard_scope (version_id, object_id, supplier_org_id, manufacturer_org_id, factory_id, is_exception, released) select v.id, object_id, supplier_org_id, manufacturer_org_id, factory_id, is_exception, false from standard_scope where version_id = p_from order by id; end if;
  end if;
  perform audit(p_user, 'CREATE', 'standard_set_version', version_label(v.id), null, std_version_facts(v) || case when p_from is not null then jsonb_build_object('copied_from', version_label(p_from)) else '{}' end);
  return v.id;
end $$;

create function public.qaf_standard_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer; i record; v standard_set_version; src standard_set_version; s standard_set; d jsonb; errs jsonb := '{}'; was jsonb; x jsonb; v_name text := squash(p -> 'values' ->> 'name'); f jsonb := coalesce(p -> 'values', '{}'); n integer; v_id bigint; g text; narrow boolean; k text; t text; sc standard_scope;
begin
  me := need(case when p ? 'name' then 'standards.change_standardset' when p ? 'id' then 'standards.change_standardsetversion' when p ? 'set' then 'standards.add_standardsetversion' else 'standards.add_standardset' end);
  perform need_core();
  perform 1 from core_head for update;
  if p ? 'name' or not p ? 'id' and not p ? 'set' then
    if v_name is null then errs := errs || '{"name": "Bắt buộc nhập."}'; elsif length(v_name) > 300 then errs := errs || '{"name": "Tối đa 300 ký tự."}'; end if;
  end if;
  if p ? 'name' then
    perform refuse_fields(errs);
    select * into s from standard_set where id = (p ->> 'name')::bigint for update;
    if s.id is null then perform refuse('Không tìm thấy bộ tiêu chuẩn này.', 'NOT_FOUND'); end if;
    was := jsonb_build_object('name', s.name, 'description', s.description); x := jsonb_build_object('name', v_name, 'description', strip(f ->> 'description'));
    if was <> x then
      update standard_set set name = v_name, description = strip(f ->> 'description') where id = s.id;
      perform audit(me, 'UPDATE', 'standard_set', s.code, was, x);
    end if;
    return jsonb_build_object('id', (select max(id) from standard_set_version where standard_set_id = s.id), 'text', 'Đã lưu tên và mô tả.');
  end if;
  select * into i from version_input(f, true); d := i.d; errs := errs || i.errs;
  if p ? 'id' then
    perform refuse_fields(errs);
    select * into v from standard_set_version where id = (p ->> 'id')::bigint for update;
    perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
    was := std_version_facts(v);
    update standard_set_version set version_label = d ->> 'version_label', valid_from = (d ->> 'valid_from')::date, valid_to = (d ->> 'valid_to')::date, source_reference = d ->> 'source_reference', exception_basis = d ->> 'exception_basis', note = d ->> 'note', lot_eval_mode = d ->> 'lot_eval_mode', nsx_rule = d ->> 'nsx_rule', mfr_lot_rule = d ->> 'mfr_lot_rule' where id = v.id returning * into v;
    perform std_touch(v.id, me);
    x := changed(was, std_version_facts(v));
    perform audit(me, 'UPDATE', 'standard_set_version', version_label(v.id), x -> 0, x -> 1);
    return jsonb_build_object('id', v.id, 'text', 'Đã lưu thông tin phiên bản.');
  elsif p ? 'set' then
    perform refuse_fields(errs);
    select * into s from standard_set where id = (p ->> 'set')::bigint for update;
    if s.id is null then perform refuse('Không tìm thấy bộ tiêu chuẩn này.', 'NOT_FOUND'); end if;
    src := std_source(s.id, p ->> 'clone');
    v_id := version_add(me, s.id, d, src.id, true);
    t := format('Đã tạo %s ở trạng thái Nháp', version_label(v_id)) || coalesce(', sao chép chỉ tiêu và phạm vi từ ' || version_label(src.id) || '.', '.');
    select count(*) into n from standard_line where version_id = v_id and sampling_method = 'NONE' and condition_type <> 'CONDITION_LOT';
    return jsonb_build_object('id', v_id, 'text', t, 'warning', case when n > 0 then format('%s chỉ tiêu của %s dùng bảng AQL dạng cũ nên phương thức lấy mẫu không được sao chép. Hãy mở từng chỉ tiêu và khai báo SM01 hoặc SM02 theo tài liệu nguồn.', n, version_label(src.id)) end);
  end if;
  perform wants(has_perm(me, 'standards.add_standardsetversion') and has_perm(me, 'standards.change_standardsetversion'));
  src := std_model(strip(p ->> 'copy'));
  g := f ->> 'group'; narrow := num_nonnulls(strip(f ->> 'supplier'), strip(f ->> 'manufacturer'), strip(f ->> 'factory')) > 0;
  if group_object(g) is null then errs := errs || '{"group": "Hãy chọn nhóm tiêu chuẩn."}'; end if;
  if strip(f ->> 'object') is null then errs := errs || '{"object": "Hãy chọn đối tượng."}';
  elsif group_object(g) <> (select type_prefix from master_item where master_code = f ->> 'object') then errs := errs || jsonb_build_object('object', format('Nhóm %s áp dụng cho đối tượng loại %s.', g, group_object(g))); end if;
  if narrow and strip(f ->> 'exception_basis') is null then errs := errs || '{"exception_basis": "Thu hẹp phạm vi: bắt buộc ghi căn cứ."}'; end if;
  if (f ->> 'exception')::boolean and not narrow then errs := errs || '{"exception": "Ngoại lệ phải gắn với nhà cung cấp, nhà sản xuất hoặc nhà máy cụ thể."}'; end if;
  perform refuse_fields(errs);
  sc := scope_input(g, f);
  insert into standard_set (code, name, description, group_code, created_by) values (new_code(g), v_name, strip(f ->> 'description'), g, me) returning * into s;
  perform audit(me, 'CREATE', 'standard_set', s.code, null, jsonb_build_object('name', s.name, 'group', s.group_code, 'description', s.description));
  v_id := version_add(me, s.id, d, src.id, false);
  perform scope_add(me, v_id, sc);
  return jsonb_build_object('id', v_id, 'text', format('Đã tạo %s ở trạng thái Nháp.', version_label(v_id)) || case when src.id is not null then format(' Đã sao chép %s chỉ tiêu từ %s.', (select count(*) from standard_line where version_id = v_id), version_label(src.id)) else ' Hãy thêm các chỉ tiêu.' end);
exception when unique_violation or check_violation or exclusion_violation then
  get stacked diagnostics k = constraint_name; perform db_refusal(k, sqlerrm); return null;
end $$;

-- p: {id, remove: pham vi} hoac {id, object, supplier, manufacturer, factory, exception}
create function public.qaf_standard_scope(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('standards.change_standardsetversion'); v standard_set_version; s standard_scope; t text;
begin
  perform need_core();
  perform 1 from core_head for update;
  select * into v from standard_set_version where id = (p ->> 'id')::bigint for update;
  perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
  if p ? 'remove' then
    select * into s from standard_scope where id = (p ->> 'remove')::bigint and version_id = v.id;
    if s.id is null then perform refuse('Không tìm thấy phạm vi.'); end if;
    t := scope_text(s);
    delete from standard_scope where id = s.id;
    perform std_touch(v.id, me);
    perform audit(me, 'DELETE', 'standard_scope', version_label(v.id), jsonb_build_object('scope', t), null);
    return jsonb_build_object('text', 'Đã bỏ phạm vi.');
  end if;
  if strip(p ->> 'object') is null then perform refuse('Đối tượng áp dụng: hãy chọn đối tượng.'); end if;
  perform scope_add(me, v.id, scope_input((select group_code from standard_set where id = v.standard_set_id), p));
  return jsonb_build_object('text', 'Đã thêm phạm vi áp dụng.');
end $$;

-- ---------------------------------------------------------------- Chi tieu
-- Bo bang AQL con chon duoc, va bo dang ghi o chinh chi tieu nay
create function qaf.open_tables(p_own bigint) returns bigint[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select v.id from sampling_standard_version v join sampling_standard s on s.id = v.sampling_standard_id where v.structure = 'CODE_LETTER' and (v.id = p_own or v.status = 'APPROVED' and (v.valid_to is null or v.valid_to >= today())) order by s.code, v.id desc) $$;
create function public.qaf_standard_line_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.change_standardsetversion'); v standard_set_version; l standard_line; e standard_line; two boolean := false; j jsonb;
begin
  select * into v from standard_set_version where id = (p ->> 'id')::bigint;
  if v.id is null then perform refuse('Không tìm thấy phiên bản tiêu chuẩn này.', 'NOT_FOUND'); end if;
  if v.status <> 'DRAFT' then perform refuse('Chỉ sửa chỉ tiêu của phiên bản Nháp.', 'STALE'); end if;
  if p ? 'line' then
    select * into l from standard_line where id = (p ->> 'line')::bigint and version_id = v.id;
    if l.id is null then perform refuse('Không tìm thấy dòng tiêu chuẩn.', 'NOT_FOUND'); end if;
    two := coalesce((select structure = 'CODE_LETTER' from sampling_standard_version where id = l.sampling_standard_version_id), false);
    e := earlier_line(l);
    j := jsonb_build_object('indicator', (select master_code from master_item where id = l.indicator_id), 'condition_type', l.condition_type, 'uom', (select master_code from master_item where id = l.uom_id), 'nominal', num(l.nominal), 'tol_minus', num(l.tol_minus), 'tol_plus', num(l.tol_plus), 'limit_min', num(l.limit_min), 'limit_max', num(l.limit_max), 'exact_value', num(l.exact_value),
      'lower_op', case when coalesce(l.lower_inclusive, l.limit_inclusive) then '1' else '0' end, 'upper_op', case when coalesce(l.upper_inclusive, l.limit_inclusive) then '1' else '0' end, 'display_decimals', l.display_decimals, 'criterion_text', l.criterion_text, 'reference_sample_ref', l.reference_sample_ref, 'method_text', l.method_text, 'note', l.note, 'na_allowed', l.na_allowed, 'required_for_approval', l.required_for_approval,
      'sampling', case when l.sampling_method = 'NONE' or l.sampling_standard_version_id is not null and not two then '' else l.sampling_method end, 'fixed_n', l.fixed_n, 'accept_rule', coalesce(l.accept_rule, case when l.fixed_ac is not null then 'COUNT' end), 'fixed_ac', l.fixed_ac, 'fixed_re', l.fixed_re)
      || case when two then jsonb_build_object('aql_set', l.sampling_standard_version_id, 'code_letter', l.code_letter, 'aql', num(l.aql)) else '{}' end || jsonb_build_object('sample_uom', (select master_code from master_item where id = l.sample_uom_id), 'sample_amount', num(l.sample_amount), 'sample_amount_uom', (select master_code from master_item where id = l.sample_amount_uom_id));
  else j := '{"lower_op": "1", "upper_op": "1", "required_for_approval": true}'; end if;
  return jsonb_build_object('id', v.id, 'line', l.id, 'label', version_label(v.id), 'row_version', v.row_version, 'values', j, 'indicators', std_choices(array['PAR']), 'units', std_choices(array['UOM']), 'can_quick', has_perm(u, 'standards.add_par_uom'),
    'sets', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'label', plan_label(w.id) || ' — ' || s.name, 'letters', (select coalesce(jsonb_agg(jsonb_build_array(c.letter, c.sample_n) order by c.display_order, c.id), '[]') from sampling_code_letter c where c.ss_version_id = w.id), 'levels', (select coalesce(jsonb_agg(num(c.aql) order by c.aql), '[]') from (select distinct aql from sampling_aql_cell where ss_version_id = w.id) c)) order by x.n), '[]')
      from unnest(open_tables(case when two then l.sampling_standard_version_id end)) with ordinality x(id, n) join sampling_standard_version w on w.id = x.id join sampling_standard s on s.id = w.sampling_standard_id),
    'earlier', case when e.id is not null then jsonb_build_object('version', (select version_label from standard_set_version where id = e.version_id), 'limits', limits_text(e), 'unit', unit_name(e.uom_id), 'sampling', sampling_text(e)) end);
end $$;

create function qaf.read_int(p_raw text, p_min integer, p_max integer, out v integer, out error text) language plpgsql immutable set search_path to qaf, pg_temp as $$
declare t text := strip(p_raw);
begin
  if t is null then return; end if;
  if t !~ '^[0-9]{1,9}$' then error := 'Chỉ nhận số nguyên.'; return; end if;
  v := t::integer;
  if v < p_min or v > p_max then error := case when v < p_min then format('Phải từ %s trở lên.', p_min) else format('Không quá %s.', p_max) end; v := null; end if;
end $$;
-- p: {id, line, row_version, values}. So mau, Ac, Re cua SM02 luon tra lai o day, khong lay tu trang.
create function public.qaf_standard_line_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  me integer := need('standards.change_standardsetversion'); v standard_set_version; o standard_line; l standard_line; f jsonb := coalesce(p -> 'values', '{}'); errs jsonb := '{}'; k record; r record; m master_item; w sampling_standard_version; ct text := f ->> 'condition_type'; how text := coalesce(f ->> 'sampling', ''); t text; numeric_ boolean; probs text[]; was jsonb; x jsonb; own bigint; nums jsonb := '{}'; ints jsonb := '{}'; refs jsonb := '{}';
begin
  perform need_core();
  perform 1 from core_head for update;
  select * into v from standard_set_version where id = (p ->> 'id')::bigint for update;
  perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
  if p ? 'line' then
    select * into o from standard_line where id = (p ->> 'line')::bigint and version_id = v.id;
    if o.id is null then perform refuse('Không tìm thấy dòng tiêu chuẩn.', 'NOT_FOUND'); end if;
    l := o; was := std_facts(o); own := o.sampling_standard_version_id;
  end if;
  -- doc cac o
  if ct is null or ct not in ('RANGE_NOMINAL', 'RANGE_MINMAX', 'MIN_ONLY', 'MAX_ONLY', 'EXACT', 'QUALITATIVE', 'FUNCTIONAL', 'REFERENCE_SAMPLE', 'CONDITION_LOT') then errs := errs || '{"condition_type": "Hãy chọn loại tiêu chuẩn."}'; end if;
  for k in select * from (values ('indicator', 'PAR'), ('uom', 'UOM'), ('sample_uom', 'UOM'), ('sample_amount_uom', 'UOM')) z(f, t) loop
    t := strip(f ->> k.f);
    if t is null then if k.f = 'indicator' then errs := errs || '{"indicator": "Hãy chọn chỉ tiêu."}'; end if; continue; end if;
    select * into m from master_item where master_code = t and type_prefix = k.t and status = 'ACTIVE';
    if m.id is null then errs := errs || jsonb_build_object(k.f, 'Mục này không còn được sử dụng. Hãy chọn mục khác.'); else refs := refs || jsonb_build_object(k.f, m.id); end if;
  end loop;
  for k in select * from unnest(array['nominal', 'tol_minus', 'tol_plus', 'limit_min', 'limit_max', 'exact_value', 'sample_amount']) z(f) loop
    t := replace(strip(f ->> k.f), ',', '.');
    continue when t is null;
    if t !~ '^-?[0-9]{1,12}(\.[0-9]{1,6})?$' then errs := errs || jsonb_build_object(k.f, 'Chỉ nhận số, tối đa 6 chữ số thập phân.'); else nums := nums || jsonb_build_object(k.f, t::numeric); end if;
  end loop;
  for k in select * from (values ('display_decimals', 0, 6), ('fixed_n', 1, 2000), ('fixed_ac', 0, 999999999), ('fixed_re', 1, 999999999)) z(f, a, b) loop
    select * into r from read_int(f ->> k.f, k.a, k.b);
    if r.error is not null then errs := errs || jsonb_build_object(k.f, r.error); elsif r.v is not null then ints := ints || jsonb_build_object(k.f, r.v); end if;
  end loop;
  if how not in ('', 'SM01', 'SM02') then errs := errs || '{"sampling": "Lựa chọn không có trong danh sách."}'; end if;
  if coalesce(f ->> 'accept_rule', '') not in ('', 'ALL', 'COUNT') then errs := errs || '{"accept_rule": "Lựa chọn không có trong danh sách."}'; end if;
  if strip(f ->> 'aql_set') is not null then
    select * into w from sampling_standard_version where id::text = f ->> 'aql_set' and id = any(open_tables(own));
    if w.id is null then errs := errs || '{"aql_set": "Bộ bảng này không chọn được nữa."}'; end if;
  end if;
  if how = 'SM01' and ct is distinct from 'CONDITION_LOT' then
    if not ints ? 'fixed_n' and not errs ? 'fixed_n' then errs := errs || '{"fixed_n": "Nhập số mẫu cố định."}'; end if;
    if coalesce(f ->> 'accept_rule', '') = '' then errs := errs || '{"accept_rule": "Chọn quy tắc chấp nhận."}'; end if;
  end if;
  if nums ? 'sample_amount' and ((nums ->> 'sample_amount')::numeric <= 0 or not refs ? 'sample_amount_uom') then errs := errs || '{"sample_amount": "Nhập số lớn hơn 0 và chọn đơn vị khối lượng, thể tích."}'; end if;
  perform refuse_fields(errs);
  -- dung dong tieu chuan: gia tri khong thuoc loai hay phuong thuc da chon thi bo, khong luu ngam
  numeric_ := cardinality(std_needs(ct)) > 0;
  if o.id is null then l.display_order := coalesce((select display_order from standard_line where version_id = v.id order by display_order desc, id desc limit 1), 0) + 1; l.count_method := 'NONCONFORMING_UNITS'; end if;
  l.version_id := v.id; l.indicator_id := (refs ->> 'indicator')::bigint; l.condition_type := ct; l.result_type := case when numeric_ then 'NUMERIC' else 'PASS_FAIL' end;
  select z.nominal, z.tol_minus, z.tol_plus, z.limit_min, z.limit_max, z.exact_value into l.nominal, l.tol_minus, l.tol_plus, l.limit_min, l.limit_max, l.exact_value
    from jsonb_to_record((select coalesce(jsonb_object_agg(n.key, n.value), '{}') from jsonb_each(nums) n where n.key = any(std_needs(ct)))) z(nominal numeric, tol_minus numeric, tol_plus numeric, limit_min numeric, limit_max numeric, exact_value numeric);
  l.uom_id := case when numeric_ then (refs ->> 'uom')::bigint end; l.display_decimals := case when numeric_ then (ints ->> 'display_decimals')::smallint end;
  l.lower_inclusive := ct not in ('RANGE_NOMINAL', 'RANGE_MINMAX', 'MIN_ONLY') or f ->> 'lower_op' is distinct from '0'; l.upper_inclusive := ct not in ('RANGE_NOMINAL', 'RANGE_MINMAX', 'MAX_ONLY') or f ->> 'upper_op' is distinct from '0'; l.limit_inclusive := l.lower_inclusive and l.upper_inclusive;
  l.criterion_text := strip(f ->> 'criterion_text'); l.reference_sample_ref := case when ct = 'REFERENCE_SAMPLE' then strip(f ->> 'reference_sample_ref') end; l.method_text := strip(f ->> 'method_text'); l.note := strip(f ->> 'note');
  l.na_allowed := coalesce((f ->> 'na_allowed')::boolean, false); l.required_for_approval := coalesce((f ->> 'required_for_approval')::boolean, false);
  l.sample_uom_id := null; l.sample_amount := null; l.sample_amount_uom_id := null;
  if ct <> 'CONDITION_LOT' then l.sample_uom_id := (refs ->> 'sample_uom')::bigint; l.sample_amount := (nums ->> 'sample_amount')::numeric; l.sample_amount_uom_id := case when l.sample_amount is not null then (refs ->> 'sample_amount_uom')::bigint end; end if;
  l.sampling_method := case when ct = 'CONDITION_LOT' or how = '' then 'NONE' else how end; l.sampling_standard_version_id := null; l.inspection_level := 'II'; l.severity := 'NORMAL'; l.fixed_n := null; l.fixed_ac := null; l.fixed_re := null; l.accept_rule := null; l.code_letter := null; l.aql := null; l.sampling_lookup := null;
  if l.sampling_method = 'SM01' then
    l.fixed_n := (ints ->> 'fixed_n')::integer; l.accept_rule := f ->> 'accept_rule';
    if l.accept_rule = 'COUNT' then l.fixed_ac := (ints ->> 'fixed_ac')::integer; l.fixed_re := (ints ->> 'fixed_re')::integer; end if;
  elsif l.sampling_method = 'SM02' then
    l.sampling_standard_version_id := w.id; l.inspection_level := '—'; l.severity := coalesce(w.inspection_mode, 'NORMAL');
    select c.letter into l.code_letter from sampling_code_letter c where c.ss_version_id = w.id and c.letter = f ->> 'code_letter';
    select c.aql into l.aql from sampling_aql_cell c where c.ss_version_id = w.id and num(c.aql) = replace(strip(f ->> 'aql'), ',', '.') limit 1;
    if l.code_letter is not null and l.aql is not null then l.sampling_lookup := aql_basis(w.id, l.code_letter::text, l.aql); end if;
  end if;
  probs := line_problems(l, false);
  if l.sampling_method = 'SM02' and w.status <> 'APPROVED' and own is distinct from w.id then probs := probs || format('Bộ bảng %s chưa phát hành hoặc đã thu hồi.', plan_label(w.id)); end if;
  perform refuse_all(probs);
  if exists (select 1 from standard_line z where z.version_id = v.id and z.indicator_id = l.indicator_id and z.id is distinct from o.id) then perform refuse('Chỉ tiêu này đã có trong phiên bản.'); end if;
  if o.id is null then
    l.id := nextval(pg_get_serial_sequence('qaf.standard_line', 'id'));
    insert into standard_line select (l).*;
  else
    update standard_line z set indicator_id = l.indicator_id, condition_type = l.condition_type, result_type = l.result_type, uom_id = l.uom_id, nominal = l.nominal, tol_minus = l.tol_minus, tol_plus = l.tol_plus, limit_min = l.limit_min, limit_max = l.limit_max, exact_value = l.exact_value, criterion_text = l.criterion_text, reference_sample_ref = l.reference_sample_ref, method_text = l.method_text,
      na_allowed = l.na_allowed, sampling_method = l.sampling_method, sampling_standard_version_id = l.sampling_standard_version_id, inspection_level = l.inspection_level, severity = l.severity, aql = l.aql, fixed_n = l.fixed_n, fixed_ac = l.fixed_ac, fixed_re = l.fixed_re, code_letter = l.code_letter, accept_rule = l.accept_rule, sample_uom_id = l.sample_uom_id, sample_amount = l.sample_amount,
      sample_amount_uom_id = l.sample_amount_uom_id, sampling_lookup = l.sampling_lookup, limit_inclusive = l.limit_inclusive, lower_inclusive = l.lower_inclusive, upper_inclusive = l.upper_inclusive, display_decimals = l.display_decimals, required_for_approval = l.required_for_approval, note = l.note where z.id = o.id;
  end if;
  select * into l from standard_line where id = l.id;
  perform std_touch(v.id, me);
  select name, master_code into k from master_item where id = l.indicator_id;
  x := case when o.id is null then jsonb_build_array(null, std_facts(l)) else changed(was, std_facts(l)) end;
  perform audit(me, case when o.id is null then 'CREATE' else 'UPDATE' end, 'standard_line', version_label(v.id) || '/' || k.master_code, nullif(x -> 0, 'null'), x -> 1);
  return jsonb_build_object('id', l.id, 'text', format('Đã lưu chỉ tiêu %s: %s. %s.', k.name, limits_text(l), sampling_text(l)), 'warnings', to_jsonb(array(select format('%s: %s (lưu nháp được, chưa phát hành được)', k.name, z.x) from unnest(line_problems(l, true)) with ordinality z(x, n) order by z.n)));
end $$;

-- p: {id, line, action: up | down | delete}
create function public.qaf_standard_line_action(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('standards.change_standardsetversion'); v standard_set_version; l standard_line; ids bigint[]; i integer; j integer;
begin
  perform need_core();
  perform 1 from core_head for update;
  if p ->> 'action' is null or p ->> 'action' not in ('up', 'down', 'delete') then perform refuse('Hành động không hợp lệ.'); end if;
  select * into v from standard_set_version where id = (p ->> 'id')::bigint for update;
  perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
  select * into l from standard_line where id = (p ->> 'line')::bigint and version_id = v.id;
  if p ->> 'action' = 'delete' then
    if l.id is null then perform refuse('Không tìm thấy dòng tiêu chuẩn.'); end if;
    perform audit(me, 'DELETE', 'standard_line', version_label(v.id) || '/' || (select master_code from master_item where id = l.indicator_id), std_facts(l), null);
    delete from standard_line where id = l.id;
    perform std_touch(v.id, me);
    return jsonb_build_object('text', 'Đã bỏ chỉ tiêu khỏi bản Nháp.');
  end if;
  ids := array(select id from standard_line where version_id = v.id order by display_order, id);
  i := array_position(ids, l.id); j := i + case p ->> 'action' when 'up' then -1 else 1 end;
  if i is null or j < 1 or j > cardinality(ids) then return jsonb_build_object('text', null); end if;
  ids[i] := ids[j]; ids[j] := l.id;
  update standard_line z set display_order = x.n from unnest(ids) with ordinality x(id, n) where z.id = x.id and z.display_order <> x.n;
  perform std_touch(v.id, me);
  perform audit(me, 'UPDATE', 'standard_set_version', version_label(v.id), null, jsonb_build_object('order', (select jsonb_agg(m.master_code order by x.n) from unnest(ids) with ordinality x(id, n) join standard_line z on z.id = x.id join master_item m on m.id = z.indicator_id)));
  return jsonb_build_object('text', null);
end $$;

-- Them nhanh chi tieu (PAR) hoac don vi (UOM) ngay khi soan tieu chuan, khong can quyen Danh muc chung (QD80). p: {type, name, short_name, note, attrs}; {type, ask: true} chi doc o can nhap
create function public.qaf_standard_quick(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('standards.add_par_uom'); v_type text := p ->> 'type'; v_target bigint; t text; errs jsonb := '{}'; a record; x text; m master_item; n integer; v_name text := squash(normalize(p ->> 'name', NFC));
begin
  if v_type is null or v_type not in ('PAR', 'UOM') then perform refuse('Bạn không có quyền thêm mục này.', 'NOT_ALLOWED'); end if;
  if (p ->> 'ask')::boolean then return jsonb_build_object('attrs', (select coalesce(jsonb_agg(jsonb_build_object('key', z.key, 'label', z.label, 'options', (select jsonb_agg(jsonb_build_array(o ->> 'code', o ->> 'label') order by i) from jsonb_array_elements(z.options) with ordinality w(o, i))) order by z.pos), '[]') from system_attrs(v_type) z)); end if;
  perform need_core();
  perform 1 from core_head for update;
  m.attrs := '{}'; v_target := structure_for(v_type, null);
  if v_name is null then errs := errs || '{"name": "Tên không được để trống."}'; elsif length(v_name) > 300 then errs := errs || '{"name": "Tên: tối đa 300 ký tự."}'; end if;
  if length(strip(p ->> 'short_name')) > 100 then errs := errs || '{"short_name": "Tối đa 100 ký tự."}'; end if;
  select z.master_code into t from master_item z where z.type_prefix = v_type and z.status <> 'RETIRED' and fold(z.name) = fold(v_name) order by z.master_code limit 1;
  if t is not null then errs := errs || jsonb_build_object('name', format('Đã có %s cùng tên (%s).', v_type, t)); end if;
  for a in select * from system_attrs(v_type) loop
    x := strip(p -> 'attrs' ->> a.key);
    continue when x is null;
    if a.options is not null and not exists (select 1 from jsonb_array_elements(a.options) w where w ->> 'code' = x) then errs := errs || jsonb_build_object('attr_' || a.key, 'Lựa chọn không có trong danh sách.');
    elsif length(x) > 200 then errs := errs || jsonb_build_object('attr_' || a.key, 'Tối đa 200 ký tự.'); else m.attrs := m.attrs || jsonb_build_object(a.key, x); end if;
  end loop;
  perform refuse_fields(errs);
  select string_agg(f.label, ', ' order by f.pos) into t from structure_fields(v_target) f where f.required;
  if t is not null then perform refuse(format('Loại này đang có trường mở rộng bắt buộc (%s). Hãy nhờ người quản lý Master Data khai báo đầy đủ.', t)); end if;
  insert into master_counter (type_prefix) values (v_type) on conflict do nothing;
  update master_counter set last_no = last_no + 1 where type_prefix = v_type returning last_no into n;
  insert into master_item (master_code, type_prefix, name, short_name, status, note, attrs, schema_version_id, created_by, updated_by) values (v_type || '-' || lpad(n::text, 6, '0'), v_type, v_name, strip(p ->> 'short_name'), 'ACTIVE', strip(p ->> 'note'), m.attrs, v_target, me, me) returning * into m;
  perform audit(me, 'CREATE', 'master_item', m.master_code, null, master_snapshot(m) || '{"via": "standards"}');
  return jsonb_build_object('code', m.master_code, 'label', m.master_code || ' — ' || m.name, 'text', format('Đã thêm %s — %s vào Master Data.', m.master_code, m.name));
end $$;

-- ---------------------------------------------------------------- Vong doi chung cua tieu chuan va bo bang lay mau
-- Nguoi soan hoac da sua khong duoc tu phe duyet. p: {id, action, row_version, reason, valid_to, end_previous}
create function qaf.std_change(p_std boolean, p jsonb) returns jsonb language plpgsql set search_path to qaf, pg_temp as $$
declare
  me integer := need(case when p_std then 'standards.view_standardset' else 'standards.view_samplingstandard' end); act text := p ->> 'action'; v standard_set_version; w sampling_standard_version; f record; e record; c record; o standard_set_version; m sampling_source_mark; writer boolean; releaser boolean; v_reason text := squash(p ->> 'reason'); extra jsonb := '{}'; v_label text; prev bigint[]; alone jsonb := '[]'; ids bigint[]; k text; carried text[] := '{}';
begin
  perform need_core();
  select * into e from parse_day(p ->> 'valid_to');
  if e.error is not null then perform refuse(format('Ngày kết thúc: %s.', e.error)); end if;
  select * into f from (values ('submit', 'DRAFT', 'REVIEW', true, false), ('return', 'REVIEW', 'DRAFT', true, true), ('approve', 'REVIEW', 'APPROVED', false, true), ('end', 'APPROVED', 'APPROVED', false, true), ('withdraw', 'APPROVED', 'SUPERSEDED', false, true), ('retire', 'DRAFT', 'RETIRED', true, true)) z(a, src, dst, w, r) where z.a = act;
  if not found then perform refuse('Hành động không hợp lệ.'); end if;
  writer := has_perm(me, case when p_std then 'standards.change_standardsetversion' else 'standards.change_samplingstandardversion' end); releaser := has_perm(me, 'standards.approve_standard');
  perform wants(f.w and writer or f.r and releaser);
  if act in ('return', 'withdraw', 'retire') and v_reason is null then perform refuse('Bắt buộc ghi lý do.'); end if;
  perform 1 from core_head for update;
  if p_std then select * into v from standard_set_version where id = (p ->> 'id')::bigint for update; v_label := version_label(v.id);
  else select * into w from sampling_standard_version where id = (p ->> 'id')::bigint for update; v_label := plan_label(w.id); end if;
  perform still(coalesce(v.status, w.status), f.src, coalesce(v.row_version, w.row_version), p ->> 'row_version');
  if act in ('submit', 'approve') then
    if p_std then select * into c from std_review(v); else select * into c from plan_check(w); end if;
    perform refuse_all(c.problems);
  end if;
  if act = 'approve' then
    if coalesce(v.created_by, w.created_by) = me or coalesce(v.contributors, w.contributors) @> to_jsonb(me) then perform refuse('Bạn đã soạn hoặc sửa phiên bản này nên không được tự kiểm tra, phê duyệt. Cần người khác thực hiện.', 'NOT_ALLOWED'); end if;
    if p_std then
      prev := previous_versions(v);
      if cardinality(prev) > 0 and not coalesce((p ->> 'end_previous')::boolean, false) then
        perform refuse(format('Phiên bản trước của bộ này còn hiệu lực: %s. Hãy đánh dấu đồng ý kết thúc phiên bản trước, hoặc trả lại để sửa ngày hiệu lực.', (select string_agg(version_label(z.x), ', ' order by z.n) from unnest(prev) with ordinality z(x, n)))); end if;
      for o in select * from standard_set_version where id = any(prev) order by id loop
        update standard_set_version set valid_to = v.valid_from - 1, row_version = row_version + 1, updated_at = clock_timestamp() where id = o.id;
        perform audit(me, 'UPDATE', 'standard_set_version', version_label(o.id), jsonb_build_object('valid_to', o.valid_to), jsonb_build_object('valid_to', v.valid_from - 1, 'replaced_by', v_label));
      end loop;
      v.release_snapshot := std_snapshot(v); extra := jsonb_build_object('snapshot_sha256', v.release_snapshot -> 'sha256');
      if v.exception_basis is not null then v.exception_approved_by := me; end if;
      v.approved_by := me; v.approved_at := clock_timestamp();
    else
      for m in select * from carried_marks(w) loop
        insert into sampling_source_mark (ss_version_id, letter, aql, shown_text, lookup_text, used_text, note, created_by) values (w.id, m.letter, m.aql, m.shown_text, m.lookup_text, m.used_text, m.note, me);
        carried := carried || plan_label(m.ss_version_id);
      end loop;
      if cardinality(carried) > 0 then extra := jsonb_build_object('unverified_as_in', to_jsonb(array(select distinct z.x from unnest(carried) z(x) order by z.x))); end if;
      w.approved_by := me; w.approved_at := clock_timestamp();
    end if;
  elsif act = 'end' then
    if e.d is null or e.d < coalesce(v.valid_from, w.valid_from) or e.d > coalesce(v.valid_to, w.valid_to) then perform refuse('Ngày kết thúc phải từ ngày bắt đầu và không muộn hơn ngày kết thúc hiện tại.'); end if;
    extra := jsonb_build_object('valid_to', e.d); if p_std then v.valid_to := e.d; else w.valid_to := e.d; end if;
  elsif act = 'withdraw' and not p_std then
    ids := standards_with(w.id);
    if cardinality(ids) > 0 then perform refuse(format('Còn %s tiêu chuẩn đang dùng kế hoạch này: %s. Hãy phát hành phiên bản tiêu chuẩn thay thế trước khi thu hồi.', cardinality(ids), (select string_agg(version_label(z.x), ', ' order by z.n) from unnest(ids) with ordinality z(x, n)))); end if;
  end if;
  if p_std and act in ('end', 'withdraw') then
    alone := left_alone(v.id);
    if alone <> '[]' then extra := extra || jsonb_build_object('objects_without_standard', (select jsonb_agg(z.x -> 0 order by z.n) from jsonb_array_elements(alone) with ordinality z(x, n))); end if;
  end if;
  if p_std then
    update standard_set_version set status = f.dst, valid_to = v.valid_to, release_snapshot = v.release_snapshot, exception_approved_by = v.exception_approved_by, approved_by = v.approved_by, approved_at = v.approved_at, row_version = row_version + 1, updated_at = clock_timestamp() where id = v.id;
  else
    update sampling_standard_version set status = f.dst, valid_to = w.valid_to, approved_by = w.approved_by, approved_at = w.approved_at, row_version = row_version + 1 where id = w.id;
  end if;
  perform audit(me, case when act = 'end' then 'UPDATE' else 'STATUS' end, case when p_std then 'standard_set_version' else 'sampling_standard_version' end, v_label, jsonb_build_object('status', f.src), jsonb_build_object('status', f.dst) || extra || case when v_reason is not null then jsonb_build_object('reason', v_reason) else '{}' end);
  return jsonb_build_object('id', coalesce(v.id, w.id), 'text', format(case act when 'submit' then 'Đã gửi %s để kiểm tra và phê duyệt.' when 'return' then 'Đã trả %s về Nháp để sửa.' when 'approve' then 'Đã phê duyệt và phát hành %s. Phiên bản này được khóa.' when 'end' then 'Đã đặt ngày kết thúc hiệu lực cho %s. Phiếu cũ không bị ảnh hưởng.'
      when 'withdraw' then 'Đã thu hồi %s. Phiếu cũ không bị ảnh hưởng.' else 'Đã ngừng sử dụng %s. Bản này được giữ nguyên trong lịch sử, không sửa và không phát hành được nữa.' end, v_label),
    'warning', case when alone <> '[]' then format('Không còn tiêu chuẩn phát hành nào khác cho: %s. Phiếu mới của các đối tượng này sẽ báo thiếu tiêu chuẩn.', (select string_agg((z.x ->> 0) || ' ' || (z.x ->> 1), ', ' order by z.n) from jsonb_array_elements(alone) with ordinality z(x, n))) end);
exception when unique_violation or check_violation or exclusion_violation then
  get stacked diagnostics k = constraint_name; perform db_refusal(k, sqlerrm); return null;
end $$;
create function public.qaf_standard_action(p jsonb) returns jsonb language sql security definer set search_path to qaf, pg_temp as $$ select std_change(true, p) $$;
create function public.qaf_sampling_action(p jsonb) returns jsonb language sql security definer set search_path to qaf, pg_temp as $$ select std_change(false, p) $$;

-- ---------------------------------------------------------------- Thu (khong luu gi)
create function qaf.read_qty(p_raw text) returns numeric language sql immutable set search_path to qaf, pg_temp as $$ select case when replace(strip(p_raw), ',', '.') ~ '^[0-9]{1,13}(\.[0-9]{1,6})?$' then nullif(replace(strip(p_raw), ',', '.')::numeric, 0) end $$;
create function qaf.trial_plan(l qaf.standard_line, p_qty numeric) returns text language sql stable set search_path to qaf, pg_temp as $$ select plan_words(x) || coalesce(' (' || plan_label(x.ss_version_id) || ')', '') from plan_for_line(l, p_qty, null, p_qty) x where x.sample_n is not null $$;
-- p: {id, qty, values: {chi tieu: chu | PASS/FAIL/NA | [dat, khong dat, N/A]}}. Dung dung bo may danh gia cua phieu.
create function public.qaf_standard_trial(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_standardset'); v standard_set_version; l standard_line; nm text; x jsonb; q numeric := read_qty(p ->> 'qty'); pl sampling_plan; r record; c record; rows_ jsonb := '[]'; cells jsonb; errs text[]; n_all integer; n_in integer; n_na integer; n_bad integer; nums integer[]; miss text[] := '{}'; miss2 text[] := '{}'; fails text[] := '{}'; fails2 text[] := '{}'; v_res text; v_note text; t text; sug text; note text;
begin
  select * into v from standard_set_version where id = (p ->> 'id')::bigint;
  if v.id is null then perform refuse('Không tìm thấy phiên bản tiêu chuẩn này.', 'NOT_FOUND'); end if;
  if strip(p ->> 'qty') is not null and q is null then perform refuse('Cỡ lô thử phải là số lớn hơn 0.'); end if;
  for l in select * from standard_line where version_id = v.id order by display_order, id loop
    select name into nm from master_item where id = l.indicator_id;
    x := p -> 'values' -> l.id::text; errs := '{}'; cells := '[]'; v_note := null; pl := plan_for_line(l, q, null, q);
    if l.condition_type = 'CONDITION_LOT' then
      v_res := case when x #>> '{}' in ('PASS', 'FAIL') or x #>> '{}' = 'NA' and l.na_allowed then x #>> '{}' else 'INCOMPLETE' end;
      if v_res = 'INCOMPLETE' then miss2 := miss2 || nm; elsif v_res = 'FAIL' then fails2 := fails2 || nm; end if;
    else
      n_all := 0; n_in := 0; n_na := 0; n_bad := 0;
      if l.result_type = 'NUMERIC' then
        for t in select z from regexp_split_to_table(left(coalesce(x #>> '{}', ''), 4000), '[;\s\u00a0]+') z where z <> '' loop
          n_all := n_all + 1;
          select * into c from parse_cell(t, 'NUMERIC', l.na_allowed);
          if c.error is not null then errs := errs || format('“%s”: %s', t, c.error); end if;
          n_in := n_in + (c.state = 'ENTERED')::integer; n_na := n_na + (c.state = 'NA')::integer; t := coalesce(num(c.value_num), t); n_bad := n_bad + (judge_cell(l, c.state, c.value_num, null) is not distinct from 'FAIL')::integer;
          cells := cells || jsonb_build_array(jsonb_build_array(t, judge_cell(l, c.state, c.value_num, null)));
        end loop;
      elsif jsonb_typeof(x) = 'array' then
        nums := array(select case when strip(z.x #>> '{}') ~ '^[0-9]{1,9}$' then least(strip(z.x #>> '{}')::integer, 2000) else 0 end from jsonb_array_elements(x) with ordinality z(x, n) order by z.n);
        n_in := coalesce(nums[1], 0) + coalesce(nums[2], 0); n_bad := coalesce(nums[2], 0); n_na := coalesce(nums[3], 0); n_all := n_in + n_na;
        if n_na > 0 and not l.na_allowed then errs := errs || '“N/A”: N/A không được phép theo tiêu chuẩn'::text; end if;
      end if;
      if pl.sample_n is not null and n_all > pl.sample_n then errs := format('Đã nhập %s mẫu, nhiều hơn %s mẫu của kế hoạch.', n_all, pl.sample_n) || errs; end if;
      if cardinality(errs) > 0 then v_res := 'INCOMPLETE'; v_note := 'Hãy sửa giá trị nhập';
      else select * into r from evaluate_indicator(l, pl, greatest(n_all, coalesce(pl.sample_n, 0)), n_in, n_na, n_bad); v_res := r.result; v_note := r.note; end if;
      if v_res in ('INCOMPLETE', 'NO_STANDARD') then miss := miss || nm; elsif v_res = 'FAIL' then fails := fails || nm; end if;
    end if;
    rows_ := rows_ || jsonb_build_array(jsonb_build_object('line', l.id, 'result', v_res, 'plan', trial_plan(l, q), 'note', v_note, 'errors', to_jsonb(errs), 'cells', cells));
  end loop;
  if rows_ = '[]' then note := 'Chưa có chỉ tiêu.';
  elsif cardinality(miss || miss2) > 0 then note := 'Chưa đề xuất — chưa đủ dữ liệu: ' || array_to_string(miss || miss2, '; ');
  elsif cardinality(fails || fails2) > 0 then note := 'Có chỉ tiêu không đạt: ' || array_to_string(fails || fails2, '; ') || '. Người nhập chọn Không đạt, Tạm chấp nhận hoặc Tạm chấp nhận một phần.';
  else sug := 'ACCEPT'; note := 'Mọi chỉ tiêu đạt (hoặc N/A được phép), điều kiện mức lô đạt, tiêu chuẩn đầy đủ.'; end if;
  return jsonb_build_object('rows', rows_, 'suggested', sug, 'note', note);
end $$;

-- p: {} chi lay danh sach chon; {object, supplier, manufacturer, factory, on, qty, assume: ban chua phat hanh coi nhu da phat hanh}
create function public.qaf_standard_resolve(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_standardset'); a standard_set_version; s standard_scope; d record; r record; j jsonb; errs jsonb := '{}'; k record; ids jsonb := '{}'; m master_item; q numeric := read_qty(p ->> 'qty'); c text;
begin
  select * into a from standard_set_version where id::text = p ->> 'assume' and status in ('DRAFT', 'REVIEW');
  if a.id is not null then select * into s from standard_scope where version_id = a.id order by id limit 1; end if;
  j := jsonb_build_object('choices', scope_choices(null), 'assume', case when a.id is not null then jsonb_build_array(a.id, version_label(a.id)) end, 'values', jsonb_build_object('object', (select master_code from master_item where id = s.object_id), 'supplier', (select master_code from master_item where id = s.supplier_org_id), 'manufacturer', (select master_code from master_item where id = s.manufacturer_org_id),
    'factory', (select master_code from master_item where id = s.factory_id), 'on', greatest(a.valid_from, today())));
  if not p ? 'object' then return j; end if;
  for k in select * from (values ('object', array['MAT', 'PKG'], null), ('supplier', array['ORG'], 'SUPPLIER'), ('manufacturer', array['ORG'], 'MANUFACTURER'), ('factory', array['FAC'], null)) z(f, t, r) loop
    c := strip(p ->> k.f);
    if c is null then if k.f = 'object' then errs := errs || '{"object": "Hãy chọn đối tượng."}'; end if; continue; end if;
    select * into m from master_item where master_code = c and type_prefix = any(k.t) and status = 'ACTIVE' and (k.r is null or attrs ->> 'org_role' in (k.r, 'BOTH'));
    if m.id is null then errs := errs || jsonb_build_object(k.f, 'Lựa chọn không có trong danh sách.'); else ids := ids || jsonb_build_object(k.f, m.id); if k.f = 'object' then c := case m.type_prefix when 'MAT' then 'STD01' else 'STD02' end; ids := ids || jsonb_build_object('group', c); end if; end if;
  end loop;
  select * into d from parse_day(p ->> 'on');
  if d.error is not null then errs := errs || jsonb_build_object('on', d.error); elsif d.d is null then errs := errs || '{"on": "Bắt buộc nhập."}'; end if;
  if errs <> '{}' then perform refuse('Hãy sửa các ô được đánh dấu.', 'FIELDS', errs); end if;
  select * into r from resolve_standard(ids ->> 'group', (ids ->> 'object')::bigint, (ids ->> 'supplier')::bigint, (ids ->> 'manufacturer')::bigint, (ids ->> 'factory')::bigint, d.d, a.id);
  return j || jsonb_build_object('state', r.state, 'group', ids -> 'group', 'version', case when r.version_id is not null then (select version_words(v) from standard_set_version v where v.id = r.version_id) end, 'candidates', case when r.state = 'CONFLICT' then links_to(r.candidates) else '[]' end,
    'plans', (select coalesce(jsonb_agg(jsonb_build_object('name', i.name, 'limits', limits_text(l), 'unit', unit_name(l.uom_id), 'lot', l.condition_type = 'CONDITION_LOT', 'plan', trial_plan(l, q), 'units', (select x.units from plan_for_line(l, q, null, q) x)) order by l.display_order, l.id), '[]') from standard_line l join master_item i on i.id = l.indicator_id where l.version_id = r.version_id));
end $$;

-- Nguoi sua danh muc, soan hoac duyet tieu chuan cung goi DB02 lay ngay, khong phai cho 5 giay giua hai lan.
create function qaf.edits_core(p_user integer) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select bool_or(has_perm(p_user, x)) from unnest(array['core.manage_accounts', 'masterdata.add_masteritem', 'masterdata.change_masteritem', 'masterdata.add_masterrelation', 'masterdata.change_masterrelation', 'standards.change_standardset', 'standards.change_standardsetversion', 'standards.change_samplingstandardversion', 'standards.approve_standard', 'standards.add_par_uom']) x $$;
create or replace function public.qaf_sync_now(p_mode text default null) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
begin
  perform uid();
  if p_mode is not null then perform need('core.manage_accounts'); end if;
  if p_mode is not null or edits_core(uid()) or (select last_try is null or last_try < now() - interval '5 seconds' from sync_state) then perform sync_run(coalesce(p_mode = 'FULL', false), coalesce(p_mode = 'COMPARE', false)); end if;
  return sync_view(p_mode is not null);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_standards(jsonb)', 'qaf_standard(bigint)', 'qaf_standard_form(jsonb)', 'qaf_standard_save(jsonb)', 'qaf_standard_scope(jsonb)', 'qaf_standard_line_form(jsonb)', 'qaf_standard_line_save(jsonb)', 'qaf_standard_line_action(jsonb)', 'qaf_standard_quick(jsonb)', 'qaf_standard_action(jsonb)', 'qaf_sampling_action(jsonb)', 'qaf_standard_trial(jsonb)', 'qaf_standard_resolve(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
