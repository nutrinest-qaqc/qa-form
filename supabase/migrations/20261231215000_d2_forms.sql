-- D3-06 phan 2: bieu mau tren Web: soan, kiem tra, phat hanh, nhap thu. Cung quy tac va cau chu voi ban LOCAL.
-- Bieu mau chi la cau hinh: gioi han, so mau, Ac/Re luon lay tu tieu chuan. Phien ban da phat hanh khong sua; phieu giu phien ban luc lap.

-- ---------------------------------------------------------------- Ten goi va danh muc nguon tu nap
create function qaf.form_names() returns jsonb language sql immutable set search_path to '' as $$ select '{
  "status": [["DRAFT", "Nháp"], ["REVIEW", "Chờ phát hành"], ["EFFECTIVE", "Đang hiệu lực"], ["SUPERSEDED", "Đã thay thế"], ["RETIRED", "Ngừng sử dụng"]],
  "object": [["MAT", "Nguyên liệu"], ["PKG", "Bao bì"]],
  "source": [["INPUT", "Nhập trực tiếp"], ["MASTER", "Master Data"], ["STANDARD", "Tiêu chuẩn"], ["SYSTEM", "Hệ thống"], ["CALC", "Tính toán"]],
  "indicator_source": [["FORM", "Danh sách chỉ tiêu khai báo trong biểu mẫu"], ["STANDARD", "Danh sách chỉ tiêu lấy từ bộ tiêu chuẩn phù hợp"]],
  "condition": [["PACKAGING", "Điều kiện bao bì"], ["VEHICLE", "Phương tiện vận chuyển"], ["SHELF_LIFE", "Hạn sử dụng"]],
  "w": [["", "Auto"], ["XS", "XS"], ["S", "S"], ["M", "M"], ["L", "L"], ["XL", "XL"], ["FULL", "FULL"]],
  "align": [["", "Tự động"], ["left", "Trái"], ["center", "Giữa"], ["right", "Phải"]],
  "label": [["", "Trên ô nhập"], ["left", "Bên trái ô nhập"]],
  "unit": [["", "Cạnh giá trị"], ["label", "Trong tên trường"]],
  "density": [["", "Chuẩn (28px)"], ["compact", "Dày (26px)"], ["roomy", "Thoáng (34px)"]]}'::jsonb $$;
create function qaf.form_name(p_kind text, p_code text) returns text language sql immutable set search_path to qaf, pg_temp as $$ select x ->> 1 from jsonb_array_elements(form_names() -> p_kind) x where x ->> 0 = p_code $$;
create function qaf.form_label(p_id bigint) returns text language sql stable set search_path to qaf, pg_temp as $$ select g.form_code || ' ' || v.version_label from form_version v join form g on g.id = v.form_id where v.id = p_id $$;
create function qaf.form_title(f qaf.form_version) returns text language sql stable set search_path to qaf, pg_temp as $$ select coalesce(nullif(f.layout -> 'info' ->> 'title', ''), (select title from form where id = f.form_id)) $$;
create function qaf.auto_list() returns table (pos integer, key text, source text, needs text, hint text) language sql immutable set search_path to '' as $$ values
  (1, 'object_code', 'MASTER', 'package', 'Mã của nguyên liệu hoặc bao bì đã chọn'), (2, 'object_group', 'MASTER', 'package', 'Nhóm nguyên liệu hoặc nhóm bao bì của đối tượng đã chọn'), (3, 'object_ref', 'MASTER', 'package', 'Mã tham chiếu ngoài trong Master Data'),
  (4, 'supplier_code', 'MASTER', 'supplier_org', 'Theo nhà cung cấp đã chọn'), (5, 'manufacturer_code', 'MASTER', 'manufacturer_org', 'Theo nhà sản xuất đã chọn'), (6, 'factory_code', 'MASTER', 'factory', 'Theo nhà máy đã chọn'), (7, 'factory_ref', 'MASTER', 'factory', 'Mã tham chiếu ngoài trong Master Data'),
  (8, 'std_version', 'STANDARD', 'package', 'Do bộ chọn tiêu chuẩn xác định'), (9, 'std_source', 'STANDARD', 'package', 'Tài liệu nguồn của phiên bản tiêu chuẩn'), (10, 'std_validity', 'STANDARD', 'package', 'Ngày hiệu lực của phiên bản tiêu chuẩn'), (11, 'std_sampling', 'STANDARD', 'package', 'Số chỉ tiêu theo SM01, SM02 và phiên bản bảng AQL'),
  (12, 'record_code', 'SYSTEM', null, 'Hệ thống tự cấp'), (13, 'record_author', 'SYSTEM', null, 'Tài khoản tạo phiếu'), (14, 'record_created', 'SYSTEM', null, 'Giờ hệ thống khi tạo phiếu'), (15, 'record_status', 'SYSTEM', null, 'Theo quy trình xác nhận'), (16, 'record_form', 'SYSTEM', null, 'Phiên bản mà phiếu đang dùng'),
  (17, 'calc_indicators', 'CALC', null, 'Đếm chỉ tiêu lấy mẫu của phiếu'), (18, 'calc_samples', 'CALC', null, 'Đếm ô đã nhập trên tổng số ô'), (19, 'calc_failed', 'CALC', null, 'Đếm mẫu có đánh giá Không đạt'), (20, 'calc_pass_rate', 'CALC', null, 'Mẫu đạt chia mẫu đã đánh giá, một chữ số thập phân; chưa có mẫu thì để trống') $$;
-- Phieu khong the danh gia hay truy vet neu thieu cac truong nay.
create function qaf.form_core() returns text[] language sql immutable set search_path to '' as $$ select array['factory', 'package', 'received_date', 'inspection_date', 'received_qty', 'qty_uom', 'supplier_org', 'lot_no'] $$;

-- Truong bieu mau duoc dung: da phat hanh, dang dung; ghi chu luon hien cung ket luan.
create function qaf.form_lib() returns table (key text, fv bigint, label text, data_type text, system boolean, widget text, decimals integer, options jsonb, rules jsonb, master_type text, unit text, group_name text) language sql stable set search_path to qaf, pg_temp as $$
  select b.field_key, v.id, v.label, b.data_type, b.field_class = 'SYSTEM', v.widget, v.decimals, v.options, v.validation, v.master_type, field_unit(v), v.group_name from field_version v join field_library b on b.id = v.field_id where v.status = 'EFFECTIVE' and b.status = 'ACTIVE' and b.field_key <> 'note' $$;
-- Ten mot muc hien ra khi bieu mau khong dat ten rieng.
create function qaf.form_own(p_kind text, p_key text, p_type text) returns text language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(case p_kind when 'auto' then auto_label(p_key) when 'attr' then (select k.label from known_fields(p_type) k where k.key = p_key)
    else case when p_key = 'package' and form_name('object', p_type) is not null and exists (select 1 from form_lib() l where l.key = p_key) then form_name('object', p_type) else (select l.label from form_lib() l where l.key = p_key) end end, p_key) $$;

-- ---------------------------------------------------------------- Cau hinh cua bieu mau doi dau, doc theo khuon moi
create function qaf.blank_item(p_key text, p_label text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('kind', 'field', 'key', p_key, 'fv', l.fv, 'label', p_label, 'required', p_key = any(form_core()), 'readonly', false, 'default', null, 'widget', l.widget, 'range', '{}'::jsonb) from (select 1) z left join form_lib() l on l.key = p_key $$;
create function qaf.blank_group(p_key text, p_title text, p_type text, p_keys text[]) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('key', p_key, 'title', p_title, 'items', (select jsonb_agg(blank_item(k.x, case when k.x = 'package' then case when p_type is null then (select l.label from form_lib() l where l.key = 'package') else form_name('object', p_type) end end) order by k.n) from unnest(p_keys) with ordinality k(x, n))) $$;
create function qaf.by_order(p jsonb) returns jsonb language sql immutable set search_path to '' as $$ select coalesce(jsonb_agg(x.v order by coalesce((x.v ->> 'order')::numeric, 0), x.n), '[]') from jsonb_array_elements(coalesce(p, '[]')) with ordinality x(v, n) $$;
create function qaf.layout_of(f qaf.form_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select case when f.layout ->> 'schema' = 'form_layout.v2' then f.layout else jsonb_build_object('schema', 'form_layout.v2', 'info', jsonb_build_object('title', form_title(f), 'description', (select description from form where id = f.form_id)), 'object_type', 'PKG', 'standard_group', 'STD02', 'indicator_source', 'FORM', 'workflow', 'IQC_THREE_CONFIRM',
    'indicators', by_order(f.layout -> 'indicators'), 'conditions', by_order(f.layout -> 'conditions'), 'groups', jsonb_build_array(
      blank_group('g1', 'Thông tin chung và thông tin lô', null, array['factory', 'received_date', 'received_time', 'package', 'received_qty', 'qty_uom', 'supplier_org', 'manufacturer_org', 'inspection_date', 'production_date', 'coa_no', 'coa_issue_date', 'lot_no', 'container_no']),
      blank_group('g2', 'Kiểm tra với nắp', null, array['lid_manufacturer_org', 'lid_supplier_org', 'lid_lot_no']))) end $$;

-- ---------------------------------------------------------------- Kiem tra cau hinh
-- Cach trinh bay: chi giu phan khac mac dinh.
create function qaf.clean_view(p_what text, v jsonb) returns jsonb language sql immutable set search_path to qaf, pg_temp as $$
  select case p_what
    when 'item' then coalesce((select jsonb_object_agg(k, v -> k) from unnest(array['w', 'align', 'label', 'unit']) k where v ->> k <> '' and form_name(k, v ->> k) is not null), '{}') || case when coalesce((v ->> 'br')::boolean, false) then '{"br": true}'::jsonb else '{}' end || case when squash(v ->> 'help') is not null then jsonb_build_object('help', left(squash(v ->> 'help'), 300)) else '{}' end
    when 'group' then case when coalesce((v ->> 'fixed')::boolean, false) then '{"fixed": true}'::jsonb when coalesce((v ->> 'closed')::boolean, false) then '{"closed": true}' else '{}' end
    else case when v ->> 'density' <> '' and form_name('density', v ->> 'density') is not null then jsonb_build_object('density', v -> 'density') else '{}' end end $$;
create function qaf.with_view(o jsonb, v jsonb) returns jsonb language sql immutable set search_path to '' as $$ select case when v = '{}' then o else o || jsonb_build_object('view', v) end $$;

create function qaf.form_item(i jsonb, p_type text, out r jsonb, out e text) language plpgsql stable set search_path to qaf, pg_temp as $$
declare k text := i ->> 'key'; l text := norm(i ->> 'label'); v record; nm text; w text; core boolean; s text; c record; g jsonb := '{}'; d text := i ->> 'default';
begin
  if length(l) > 200 then r := i - 'view'; e := 'Tên hiển thị tối đa 200 ký tự.'; return; end if;
  if i ->> 'kind' = 'auto' then
    if exists (select 1 from auto_list() a where a.key = k) then r := jsonb_build_object('kind', 'auto', 'key', k, 'label', l); else e := format('Nguồn dữ liệu %s không có trong danh mục.', k); end if;
    return;
  elsif i ->> 'kind' = 'attr' then
    select x.fv into v from known_fields(p_type) x where x.key = k;
    r := jsonb_build_object('kind', 'attr', 'key', k, 'fv', coalesce(to_jsonb(v.fv), i -> 'fv'), 'label', l);
    if v.fv is null then e := format('Cấu trúc Master của %s không có trường “%s” nên không nạp được.', coalesce(form_name('object', p_type), 'đối tượng'), k); end if;
    return;
  elsif i ->> 'kind' is distinct from 'field' then e := 'Loại trường không hợp lệ.'; return; end if;
  select * into v from form_lib() x where x.key = k;
  if v.fv is null then r := (i - 'view') || jsonb_build_object('label', l); e := format('Trường %s không tồn tại, chưa phát hành hoặc đã ngừng dùng.', k); return; end if;
  core := k = any(form_core()); nm := coalesce(l, v.label); w := coalesce(nullif(i ->> 'widget', ''), v.widget);
  r := jsonb_build_object('kind', 'field', 'key', k, 'fv', v.fv, 'label', case when l = v.label and (k <> 'package' or v.label = coalesce(form_name('object', p_type), v.label)) then null else l end, 'required', core or coalesce((i ->> 'required')::boolean, false),
    'readonly', not v.system and coalesce((i ->> 'readonly')::boolean, false), 'default', nullif(i -> 'default', '""'), 'widget', w, 'range', g);
  if not fits(v.data_type, w) then e := format('“%s”: cách hiển thị không phù hợp với kiểu %s.', nm, cfg_name('type', v.data_type)); return; end if;
  if not v.system and v.data_type in ('int', 'decimal', 'date') then      -- gioi han rieng cua bieu mau chi duoc hep hon thu vien
    foreach s in array array['min', 'max'] loop
      select * into c from clean_value(v.data_type, v.widget, v.decimals, v.options, v.rules, v.master_type, i -> 'range' ->> s);
      if c.error is not null then r := r || jsonb_build_object('range', i -> 'range'); e := format('“%s”: giới hạn %s không hợp lệ. %s', nm, case s when 'min' then 'nhỏ nhất' else 'lớn nhất' end, c.error); return; end if;
      if c.val is not null then g := g || jsonb_build_object(s, c.val #>> '{}'); end if;
    end loop;
    r := r || jsonb_build_object('range', g);
    if (case when v.data_type = 'date' then g ->> 'min' > g ->> 'max' else (g ->> 'min')::numeric > (g ->> 'max')::numeric end) then e := format('“%s”: giới hạn nhỏ nhất phải ≤ giới hạn lớn nhất.', nm); return; end if;
  end if;
  if k in ('factory', 'package', 'received_date', 'inspection_date') then r := r || '{"default": null}'; return; end if;       -- co gia tri ngay khi lap phieu
  select * into c from clean_value(v.data_type, w, v.decimals, v.options, v.rules || g, v.master_type, d);
  if c.error is not null then r := r || jsonb_build_object('default', i -> 'default'); e := format('“%s”: giá trị mặc định không hợp lệ. %s', nm, c.error); return; end if;
  r := r || jsonb_build_object('default', c.val);
  if (r ->> 'readonly')::boolean and c.val is null then e := format('“%s”: trường chỉ đọc cần có giá trị mặc định.', nm); end if;
end $$;

-- msgs: moi viec con thieu, theo thu tu; loi khong chan luu nhap, chi chan gui va phat hanh.
create function qaf.form_check(l jsonb, out o jsonb, out errs jsonb, out general text[], out msgs text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare t text := l ->> 'object_type'; g record; i record; c record; items jsonb; id text; nm text; ti text; e text; titles text[] := '{}'; seen text[] := '{}'; labels text[] := '{}'; ord text[] := '{}'; have text[]; codes text[]; x record; src text := l ->> 'indicator_source';
begin
  errs := '{}'; general := '{}';
  o := (l - 'groups' - 'view') || jsonb_build_object('info', jsonb_build_object('title', coalesce(norm(l -> 'info' ->> 'title'), ''), 'description', strip(l -> 'info' ->> 'description')), 'standard_group', case t when 'MAT' then 'STD01' when 'PKG' then 'STD02' end, 'workflow', 'IQC_THREE_CONFIRM', 'groups', '[]'::jsonb);
  if o -> 'info' ->> 'title' = '' then general := general || 'Biểu mẫu chưa có tên.'::text; end if;
  if form_name('object', t) is null then general := general || 'Hãy chọn loại đối tượng kiểm tra.'::text; end if;
  for g in select z.v from jsonb_array_elements(coalesce(l -> 'groups', '[]')) with ordinality z(v, n) order by z.n loop
    ti := coalesce(norm(g.v ->> 'title'), ''); items := '[]'; id := g.v ->> 'key';
    e := case when ti = '' then 'Nhóm thông tin chưa có tên.' when fold(ti) = any(titles) then format('Tên nhóm “%s” bị trùng.', ti) when coalesce(g.v -> 'items', '[]') = '[]' then format('Nhóm “%s” chưa có trường nào. Hãy thêm trường hoặc bỏ nhóm.', ti) end;
    if e is not null then errs := errs || jsonb_build_object(id, e); ord := ord || id; end if;
    titles := titles || fold(ti);
    for i in select z.v from jsonb_array_elements(coalesce(g.v -> 'items', '[]')) with ordinality z(v, n) order by z.n loop
      select * into c from form_item(i.v, t);
      if c.r is null then general := general || c.e; continue; end if;
      e := c.e; id := (c.r ->> 'kind') || '-' || (c.r ->> 'key'); nm := coalesce(nullif(c.r ->> 'label', ''), form_own(c.r ->> 'kind', c.r ->> 'key', t));
      if id = any(seen) then e := format('“%s” được chọn hai lần.', nm); elsif e is null and fold(nm) = any(labels) then e := format('Tên hiển thị “%s” bị trùng trong biểu mẫu.', nm); end if;
      if e is not null then errs := errs || jsonb_build_object(id, e); if id <> all(ord) then ord := ord || id; end if; end if;
      seen := seen || id; labels := labels || fold(nm);
      items := items || with_view(c.r, clean_view('item', i.v -> 'view'));
    end loop;
    o := jsonb_set(o, '{groups}', (o -> 'groups') || with_view(jsonb_build_object('key', g.v ->> 'key', 'title', ti, 'items', items), clean_view('group', g.v -> 'view')));
  end loop;
  o := with_view(o, clean_view('form', l -> 'view'));
  have := array(select z.v ->> 'key' from jsonb_path_query(o, '$.groups[*].items[*]') z(v) where z.v ->> 'kind' = 'field');
  select string_agg(form_own('field', k.x, t), ', ' order by k.n) into e from unnest(form_core()) with ordinality k(x, n) where k.x <> all(have) and exists (select 1 from form_lib() b where b.key = k.x);
  if e is not null then general := general || format('Thiếu trường cốt lõi bắt buộc: %s.', e); end if;
  for x in select a.key, a.needs from jsonb_path_query(o, '$.groups[*].items[*]') with ordinality z(v, n) join auto_list() a on a.key = z.v ->> 'key' where z.v ->> 'kind' = 'auto' and a.needs <> all(have) order by z.n loop
    id := 'auto-' || x.key;
    if not errs ? id then errs := errs || jsonb_build_object(id, format('“%s” cần trường “%s” trong biểu mẫu.', auto_label(x.key), (select coalesce(max(b.label), x.needs) from form_lib() b where b.key = x.needs))); ord := ord || id; end if;
  end loop;
  if src is null or src not in ('FORM', 'STANDARD') then general := general || 'Hãy chọn nguồn chỉ tiêu.'::text; end if;
  if src = 'STANDARD' then o := o || '{"indicators": []}'; end if;                                                        -- hai nguon khong bao gio tron lan
  codes := array(select z.v ->> 'par' from jsonb_array_elements(coalesce(o -> 'indicators', '[]')) with ordinality z(v, n) order by z.n);
  if src = 'FORM' and cardinality(codes) = 0 then general := general || 'Nguồn chỉ tiêu là Biểu mẫu nhưng chưa có chỉ tiêu nào.'::text; end if;
  codes := codes || array(select z.v ->> 'par' from jsonb_array_elements(coalesce(o -> 'conditions', '[]')) with ordinality z(v, n) where z.v ->> 'par' <> '' order by z.n);
  if (select count(distinct z.x) from unnest(codes) z(x)) < cardinality(codes) then general := general || 'Có chỉ tiêu bị khai báo trùng.'::text; end if;
  general := general || array(select format('Chỉ tiêu %s không tồn tại hoặc không còn được sử dụng.', z.x || coalesce(' — ' || m.name, '')) from unnest(codes) with ordinality z(x, n) left join master_item m on m.master_code = z.x and m.type_prefix = 'PAR' where m.status is distinct from 'ACTIVE' order by z.n);
  general := general || array(select format('Chưa chọn nội dung cho điều kiện “%s”.', z.v ->> 1) from jsonb_array_elements(form_names() -> 'condition') with ordinality z(v, n)
    where not exists (select 1 from jsonb_array_elements(coalesce(o -> 'conditions', '[]')) q where q ->> 'code' = z.v ->> 0 and q ->> 'par' <> '') order by z.n);
  msgs := array(select errs ->> k.x from unnest(ord) with ordinality k(x, n) order by k.n) || general;
end $$;

create function qaf.form_problems(f qaf.form_version) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare c record;
begin
  if f.layout ->> 'schema' is distinct from 'form_layout.v2' then return array['Khuôn biểu mẫu cũ đã ngừng dùng cho phiên bản mới (QD219). Hãy bấm “Tạo phiên bản mới” để chuyển sang khuôn mới.']; end if;
  select * into c from form_check(f.layout);
  if cardinality(c.msgs) = 0 and c.o <> f.layout then return array['Thư viện trường hoặc cấu trúc Master đã có phiên bản mới hơn cho một số trường. Hãy trả về Nháp, mở Sửa và lưu lại để cập nhật.']; end if;
  return c.msgs;
end $$;

-- Ma kiem cua cau hinh: van ban JSON sap theo ten khoa, khong khoang trang, giong het ban LOCAL.
create function qaf.canon(j jsonb) returns text language plpgsql immutable set search_path to qaf, pg_temp as $$
begin
  return case jsonb_typeof(j) when 'object' then '{' || coalesce((select string_agg(to_jsonb(e.key)::text || ':' || canon(e.value), ',' order by e.key collate "C") from jsonb_each(j) e), '') || '}'
    when 'array' then '[' || coalesce((select string_agg(canon(e.v), ',' order by e.n) from jsonb_array_elements(j) with ordinality e(v, n)), '') || ']' else j::text end;
end $$;

-- ---------------------------------------------------------------- So sanh va doc thanh loi
create function qaf.view_words(v jsonb) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select concat_ws(', ', 'rộng ' || nullif(v ->> 'w', ''), 'căn ' || fold(form_name('align', nullif(v ->> 'align', ''))), case when v ->> 'label' <> '' then 'nhãn bên trái' end, case when v ->> 'unit' <> '' then 'đơn vị trong tên trường' end,
    case when (v ->> 'br')::boolean then 'xuống hàng' end, 'trợ giúp “' || nullif(v ->> 'help', '') || '”') $$;
create function qaf.group_words(v jsonb) returns text language sql immutable set search_path to '' as $$ select case when (v ->> 'fixed')::boolean then 'không thu gọn được' when (v ->> 'closed')::boolean then 'mặc định thu gọn' else 'mặc định mở' end $$;
create function qaf.day_words(t text) returns text language sql immutable set search_path to '' as $$ select regexp_replace(t, '^(\d{4})-(\d\d)-(\d\d)$', '\3/\2/\1') $$;
create function qaf.range_words(r jsonb) returns text[] language sql immutable set search_path to qaf, pg_temp as $$ select array_remove(array['từ ' || day_words(nullif(r ->> 'min', '')), 'đến ' || day_words(nullif(r ->> 'max', ''))], null) $$;
create function qaf.item_words(i jsonb) returns text language sql stable set search_path to qaf, pg_temp as $$
  select z.l || case i ->> 'kind' when 'auto' then ' (tự nạp)' when 'attr' then ' (nạp từ Master)' else ' (' || array_to_string(array_remove(array[case when (i ->> 'required')::boolean then 'bắt buộc' else 'tùy chọn' end, case when (i ->> 'readonly')::boolean then 'chỉ đọc' end, 'mặc định ' || day_words(i ->> 'default')], null)
      || range_words(i -> 'range'), ', ') || ', ' || coalesce(fold((select x ->> 1 from jsonb_array_elements(cfg_names() -> 'widget') x where x ->> 0 = i ->> 'widget')), '') || ')' end
    from (select coalesce(nullif(i ->> 'label', ''), case when i ->> 'kind' = 'auto' then auto_label(i ->> 'key') else (select v.label from field_version v where v.id = (i ->> 'fv')::bigint) end, i ->> 'key') as l) z $$;
create function qaf.layout_items(l jsonb) returns table (id text, i jsonb, g text, n bigint) language sql immutable set search_path to '' as $$
  select z.id, (array_agg(z.v order by z.n desc))[1], (array_agg(z.g order by z.n desc))[1], min(z.n) from (select (i.v ->> 'kind') || '-' || (i.v ->> 'key') as id, i.v, g.v ->> 'title' as g, row_number() over (order by g.n, i.n) as n
    from jsonb_array_elements(coalesce(l -> 'groups', '[]')) with ordinality g(v, n) cross join lateral jsonb_array_elements(coalesce(g.v -> 'items', '[]')) with ordinality i(v, n)) z group by z.id $$;

create function qaf.form_diff(a jsonb, b jsonb) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  with x as (select * from layout_items(a)), y as (select * from layout_items(b)), ga as (select z.v ->> 'key' as k, z.v ->> 'title' as t, group_words(z.v -> 'view') as w, z.n from jsonb_array_elements(coalesce(a -> 'groups', '[]')) with ordinality z(v, n)),
    gb as (select z.v ->> 'key' as k, z.v ->> 'title' as t, group_words(z.v -> 'view') as w, z.n from jsonb_array_elements(coalesce(b -> 'groups', '[]')) with ordinality z(v, n)),
    both_ as (select x.id, x.n as na, y.n as nb, x.g as g1, y.g as g2, x.i as i1, y.i as i2, item_words(x.i) as p, item_words(y.i) as q, view_words(x.i -> 'view') as v1, view_words(y.i -> 'view') as v2 from x join y on y.id = x.id),
    s as (select coalesce(a -> 'view' ->> 'density', '') as da, coalesce(b -> 'view' ->> 'density', '') as db)
  select array(select r.t from (
    select 1 as g, k.n, 0 as m, format('Đổi %s: %s → %s', k.w, coalesce(nullif(a -> 'info' ->> k.k, ''), '—'), coalesce(nullif(b -> 'info' ->> k.k, ''), '—')) as t from (values (1, 'title', 'tên'), (2, 'description', 'mô tả')) k(n, k, w) where a -> 'info' ->> k.k is distinct from b -> 'info' ->> k.k
    union all select 2, gb.n, 0, 'Thêm nhóm: ' || gb.t from gb where gb.k not in (select ga.k from ga)
    union all select 3, ga.n, 0, 'Bỏ nhóm: ' || ga.t from ga where ga.k not in (select gb.k from gb)
    union all select 4, gb.n, 0, format('Đổi tên nhóm: %s → %s', ga.t, gb.t) from gb join ga on ga.k = gb.k where ga.t <> gb.t
    union all select 5, y.n, 0, format('Thêm trường: %s vào nhóm %s', item_words(y.i), y.g) from y where y.id not in (select x.id from x)
    union all select 6, x.n, 0, 'Bỏ trường: ' || item_words(x.i) from x where x.id not in (select y.id from y)
    union all select 7, z.nb, 1, case when z.p <> z.q then format('Đổi trường: %s → %s', z.p, z.q) else z.q || ': dùng phiên bản mới của trường trong thư viện' end from both_ z where z.p <> z.q or z.i1 ->> 'fv' is distinct from z.i2 ->> 'fv'
    union all select 7, z.nb, 2, format('Chuyển %s sang nhóm %s', split_part(z.q, ' (', 1), z.g2) from both_ z where z.g1 <> z.g2 and z.g1 in (select gb.t from gb)
    union all select 7, z.nb, 3, format('Bố cục %s: %s → %s', split_part(z.q, ' (', 1), coalesce(nullif(z.v1, ''), 'mặc định'), coalesce(nullif(z.v2, ''), 'mặc định')) from both_ z where z.v1 <> z.v2
    union all select 8, gb.n, 0, format('Nhóm %s: %s → %s', gb.t, ga.w, gb.w) from gb join ga on ga.k = gb.k where ga.w <> gb.w
    union all select 9, 0, 0, format('Mật độ bảng mẫu: %s → %s', form_name('density', s.da), form_name('density', s.db)) from s where coalesce(a, '{}') <> '{}' and s.da <> s.db
    union all select 10, 0, 0, 'Đổi thứ tự' where (select array_agg(z.id order by z.na) from both_ z) is distinct from (select array_agg(z.id order by z.nb) from both_ z) or (select array_agg(ga.k order by ga.n) from ga join gb on gb.k = ga.k) is distinct from (select array_agg(ga.k order by gb.n) from ga join gb on gb.k = ga.k)
    union all select 11, 0, 0, format('Đổi nguồn chỉ tiêu: %s → %s', coalesce(nullif(a ->> 'indicator_source', ''), '—'), b ->> 'indicator_source') where a ->> 'indicator_source' is distinct from b ->> 'indicator_source'
    union all select 12, 0, 0, format('Đổi danh sách chỉ tiêu: %s → %s chỉ tiêu', jsonb_array_length(coalesce(a -> 'indicators', '[]')), jsonb_array_length(coalesce(b -> 'indicators', '[]'))) where jsonb_path_query_array(coalesce(a, '{}'), '$.indicators[*].par') <> jsonb_path_query_array(coalesce(b, '{}'), '$.indicators[*].par')
    union all select 13, 0, 0, 'Đổi điều kiện nhận lô' where jsonb_path_query_array(coalesce(a, '{}'), '$.conditions[*].par') <> jsonb_path_query_array(coalesce(b, '{}'), '$.conditions[*].par')) r order by r.g, r.n, r.m) $$;

create function qaf.form_facts(f qaf.form_version) returns jsonb language sql immutable set search_path to '' as $$ select jsonb_build_object('version', f.version_label, 'status', f.status, 'layout', f.layout, 'note', f.note) $$;
create function qaf.form_lines(p_action text, b jsonb, a jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select to_jsonb(case when p_action = 'STATUS' then array[coalesce(form_name('status', b ->> 'status'), '') || ' → ' || coalesce(form_name('status', a ->> 'status'), '')] else '{}' end || case when p_action = 'UPDATE' and a ? 'layout' then form_diff(b -> 'layout', a -> 'layout') else '{}' end
    || case when a ->> 'reason' <> '' then array['Lý do: ' || (a ->> 'reason')] else '{}' end || case when a ->> 'note' <> '' and a ->> 'note' is distinct from b ->> 'note' then array['Ghi chú: ' || (a ->> 'note')] else '{}' end) $$;

-- ---------------------------------------------------------------- Doc
-- p {q, module, status, show: '' | history | all}
create function public.qaf_forms(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare me integer := need('formcfg.view_form'); q text := strip(p ->> 'q'); st text := coalesce(strip(p ->> 'status'), ''); sh text := coalesce(strip(p ->> 'show'), ''); g form; e form_version; w form_version; c form_version; v form_version; rows_ jsonb := '[]'; hidden integer := 0; used boolean; outs bigint[]; one jsonb;
begin
  if st = 'RETIRED' then sh := 'history'; elsif sh not in ('history', 'all') then sh := ''; end if;
  for g in select * from form order by form_code collate "C" loop
    select * into e from form_version where form_id = g.id and status = 'EFFECTIVE' order by id desc limit 1; select * into w from form_version where form_id = g.id and status in ('DRAFT', 'REVIEW') order by id desc limit 1;
    select * into c from form_version where form_id = g.id order by status = 'EFFECTIVE' desc, status in ('DRAFT', 'REVIEW') desc, id desc limit 1;
    continue when strip(p ->> 'module') is not null and g.module_code <> strip(p ->> 'module') or st not in ('', 'RETIRED') and st is distinct from e.status and st is distinct from w.status
      or q is not null and not (has_plain(g.form_code, q) or has_plain(g.title, q) or coalesce(has_plain(g.description, q), false) or coalesce(has_plain(form_title(c), q), false));
    outs := array(select id from form_version where form_id = g.id and status = 'RETIRED' order by id desc); used := e.id is not null or w.id is not null or c.id is null;
    one := jsonb_build_object('code', g.form_code, 'module', g.module_code);
    if used and sh <> 'history' then
      rows_ := rows_ || (one || jsonb_build_object('title', coalesce(form_title(c), g.title), 'id', c.id, 'object', form_name('object', object_type(c)), 'eff', case when e.id is not null then jsonb_build_object('id', e.id, 'version', e.version_label, 'from', e.effective_from, 'by', username(e.released_by), 'at', e.released_at) end,
        'work', case when w.id is not null then jsonb_build_object('id', w.id, 'version', w.version_label, 'status', w.status, 'name', form_name('status', w.status)) end)); end if;
    if sh <> '' then
      for v in select * from form_version where id = any(case when cardinality(outs) > 0 then outs when used then '{}' else array[(select max(id) from form_version where form_id = g.id)] end) order by id desc loop
        rows_ := rows_ || (one || jsonb_build_object('title', form_title(v), 'id', v.id, 'object', form_name('object', object_type(v)), 'out', jsonb_build_object('version', v.version_label, 'status', v.status, 'name', form_name('status', v.status)))); end loop;
    else hidden := hidden + case when cardinality(outs) > 0 then cardinality(outs) when used then 0 else 1 end; end if;
  end loop;
  return jsonb_build_object('rows', rows_, 'hidden', hidden, 'show', sh, 'names', form_names(), 'can_create', has_perm(me, 'formcfg.add_form'));
end $$;

-- Mot muc cua bieu mau thanh loi.
create function qaf.shown_item(i jsonb, p_type text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('key', i ->> 'key', 'view', view_words(i -> 'view'), 'label', coalesce(nullif(i ->> 'label', ''), case when i ->> 'kind' = 'auto' then auto_label(i ->> 'key') when v.id is not null and i ->> 'key' = 'package' then form_name('object', p_type) end, v.label, i ->> 'key'))
    || case i ->> 'kind' when 'auto' then jsonb_build_object('type', 'Hiển thị', 'source', coalesce(form_name('source', a.source), '?'), 'rule', 'Tự nạp, chỉ đọc', 'widget', '', 'note', coalesce(a.hint, ''))
      else jsonb_build_object('type', coalesce(cfg_name('type', b.data_type), '?'), 'no', v.version_no, 'unit', coalesce(field_unit(v), '')) || case when i ->> 'kind' = 'attr' then jsonb_build_object('source', 'Master Data', 'rule', 'Tự nạp từ đối tượng, chỉ đọc', 'widget', '', 'note', '')
        when i ->> 'key' in ('lot_no', 'production_date') then jsonb_build_object('source', 'Nhập trực tiếp', 'widget', '', 'core', i ->> 'key' = any(form_core()), 'rule', 'Khai báo theo dòng lô', 'note', 'Phiếu mới nhập ở khối “Thông tin lô sản xuất”; quy định bắt buộc lấy từ tiêu chuẩn')
        else jsonb_build_object('source', 'Nhập trực tiếp', 'widget', coalesce((select x ->> 1 from jsonb_array_elements(cfg_names() -> 'widget') x where x ->> 0 = i ->> 'widget'), ''), 'core', i ->> 'key' = any(form_core()),
          'rule', array_to_string(array_remove(array[case when (i ->> 'required')::boolean then 'Bắt buộc' else 'Tùy chọn' end, case when (i ->> 'readonly')::boolean then 'chỉ đọc' end], null) || range_words(i -> 'range'), ', '), 'note', coalesce('Mặc định: ' || day_words(i ->> 'default'), '')) end end
    from (select 1) z left join field_version v on v.id = (i ->> 'fv')::bigint left join field_library b on b.id = v.field_id left join auto_list() a on i ->> 'kind' = 'auto' and a.key = i ->> 'key' $$;

create function public.qaf_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare me integer := need('formcfg.view_form'); f form_version; g form; l jsonb; o form_version; old boolean; wrote boolean; wr boolean := has_perm(me, 'formcfg.change_formversion'); rl boolean := has_perm(me, 'formcfg.release_form'); t text;
begin
  select * into f from form_version where id::text = p ->> 'id';
  if f.id is null then perform refuse('Không tìm thấy phiên bản biểu mẫu này.', 'NOT_FOUND'); end if;
  select * into g from form where id = f.form_id; l := layout_of(f); t := object_type(f); old := f.layout ->> 'schema' is distinct from 'form_layout.v2'; wrote := cfg_self(me, f.created_by, f.contributors);
  select * into o from form_version where form_id = g.id and id < f.id and (status in ('EFFECTIVE', 'SUPERSEDED') or status = 'RETIRED' and released_at is not null) order by id desc limit 1;
  return jsonb_build_object('id', f.id, 'code', g.form_code, 'module', g.module_code, 'version', f.version_label, 'name', form_label(f.id), 'title', form_title(f), 'description', l -> 'info' ->> 'description', 'status', f.status, 'status_name', form_name('status', f.status), 'object_type', t, 'object', form_name('object', t),
    'standard_group', l -> 'standard_group', 'old', old, 'note', f.note, 'row_version', f.row_version, 'writers', usernames(f.contributors), 'author', username(f.created_by), 'at', f.created_at, 'releaser', username(f.released_by), 'released_at', f.released_at, 'from', f.effective_from, 'sha', f.config_sha256,
    'problems', case when f.status in ('DRAFT', 'REVIEW') then to_jsonb(form_problems(f)) else '[]' end,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('title', x.v ->> 'title', 'view', group_words(x.v -> 'view'), 'rows', (select coalesce(jsonb_agg(shown_item(i.v, t) order by i.n), '[]') from jsonb_array_elements(coalesce(x.v -> 'items', '[]')) with ordinality i(v, n))) order by x.n), '[]') from jsonb_array_elements(l -> 'groups') with ordinality x(v, n)),
    'source', l ->> 'indicator_source', 'source_text', form_name('indicator_source', l ->> 'indicator_source'), 'density', form_name('density', coalesce(l -> 'view' ->> 'density', '')),
    'indicators', (select coalesce(jsonb_agg(jsonb_build_array(x.v ->> 'par', coalesce(m.name, '?')) order by x.n), '[]') from jsonb_array_elements(by_order(l -> 'indicators')) with ordinality x(v, n) left join master_item m on m.master_code = x.v ->> 'par'),
    'conditions', (select coalesce(jsonb_agg(jsonb_build_array(k.v ->> 1, coalesce(m.name, '?')) order by k.n, x.n), '[]') from jsonb_array_elements(form_names() -> 'condition') with ordinality k(v, n) join jsonb_array_elements(by_order(l -> 'conditions')) with ordinality x(v, n) on x.v ->> 'code' = k.v ->> 0 left join master_item m on m.master_code = x.v ->> 'par'),
    'versions', (select jsonb_agg(jsonb_build_object('id', v.id, 'version', v.version_label, 'status', v.status, 'name', form_name('status', v.status), 'from', v.effective_from, 'author', username(v.created_by), 'releaser', username(v.released_by)) order by v.id desc) from form_version v where v.form_id = g.id),
    'diff', case when o.id is not null then jsonb_build_object('version', o.version_label, 'old', o.layout ->> 'schema' is distinct from 'form_layout.v2', 'lines', to_jsonb(form_diff(layout_of(o), l))) end,
    'can', jsonb_build_object('edit', f.status = 'DRAFT' and wr and not old, 'review', f.status = 'DRAFT' and wr, 'release', f.status = 'REVIEW' and rl and not wrote, 'self', f.status = 'REVIEW' and rl and wrote, 'back', f.status = 'REVIEW' and (rl or wr), 'retire', f.status in ('DRAFT', 'EFFECTIVE') and (rl or f.status = 'DRAFT' and wr),
      'new', has_perm(me, 'formcfg.add_formversion') and not exists (select 1 from form_version v where v.form_id = g.id and v.status in ('DRAFT', 'REVIEW')), 'copy', has_perm(me, 'formcfg.add_form') and f.status <> 'RETIRED'),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'user', a.username, 'action', case a.action when 'CREATE' then 'Tạo phiên bản' when 'UPDATE' then 'Sửa cấu hình' when 'STATUS' then 'Đổi trạng thái' else a.action end, 'lines', form_lines(a.action, a.before, a.after)) order by a.id desc), '[]')
      from (select * from audit_log where entity = 'form_version' and entity_id = form_label(f.id) order by id desc limit 100) a));
end $$;

-- So phieu cua Database nay dang dung phien ban; trang Web cong hai Database.
create function public.qaf_form_use(p jsonb) returns integer language plpgsql stable security definer set search_path to qaf, pg_temp as $$
begin perform need('formcfg.view_form'); return (select count(*) from iqc_record where form_version_id::text = p ->> 'id'); end $$;

create function qaf.form_sources() returns table (id bigint, name text, type text) language sql stable set search_path to qaf, pg_temp as $$
  select v.id, form_label(v.id) || ' — ' || form_title(v), object_type(v) from form g cross join lateral (select * from form_version x where x.form_id = g.id and x.status <> 'RETIRED' order by x.status = 'EFFECTIVE' desc, x.id desc limit 1) v order by g.form_code collate "C" $$;

-- p {} trang tao bieu mau moi; {id} trang soan ban nhap
create function public.qaf_form_form(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare f form_version; c record; t text;
begin
  perform need(case when p ? 'id' then 'formcfg.change_formversion' else 'formcfg.add_form' end);
  if not p ? 'id' then return jsonb_build_object('names', form_names(), 'sources', (select coalesce(jsonb_agg(jsonb_build_array(s.id, s.name, s.type)), '[]') from form_sources() s)); end if;
  select * into f from form_version where id::text = p ->> 'id';
  if f.id is null then perform refuse('Không tìm thấy phiên bản biểu mẫu này.', 'NOT_FOUND'); end if;
  if f.status <> 'DRAFT' or f.layout ->> 'schema' is distinct from 'form_layout.v2' then perform refuse('Chỉ phiên bản Nháp mới sửa được. Phiên bản đã phát hành không thay đổi: hãy tạo phiên bản mới.', 'STALE'); end if;
  select * into c from form_check(f.layout); t := object_type(f);
  return jsonb_build_object('id', f.id, 'name', form_label(f.id), 'row_version', f.row_version, 'note', f.note, 'layout', f.layout, 'errors', c.errs, 'general', to_jsonb(c.general), 'object', form_name('object', t), 'names', cfg_names() || form_names(),
    'pars', (select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.name) order by m.master_code collate "C"), '[]') from master_item m where m.type_prefix = 'PAR' and m.status = 'ACTIVE'),
    'palette', (select jsonb_agg(z.j order by z.a, z.b, z.c) from (
      select case when l.system then 1 else 2 end as a, plain(l.group_name) as b, coalesce(k.pos, 0) + l.fv as c, jsonb_build_object('id', 'field-' || l.key, 'kind', 'field', 'key', l.key, 'set', case when l.system then 'Trường của phiếu kiểm tra' else 'Thư viện trường: ' || l.group_name end, 'name', form_own('field', l.key, t), 'source', 'Nhập trực tiếp', 'type', l.data_type, 'type_name', cfg_name('type', l.data_type), 'unit', l.unit,
        'core', l.key = any(form_core()), 'system', l.system, 'start', l.key in ('factory', 'package', 'received_date', 'inspection_date'), 'widget', l.widget, 'ranged', not l.system and l.data_type in ('int', 'decimal', 'date'), 'own', array_to_string(range_words(l.rules), ', '),
        'choices', case when l.data_type in ('enum', 'master_ref') and l.key not in ('factory', 'package') then field_choices(l.data_type, l.options, l.master_type, null, l.fv) end) as j from form_lib() l left join core_fields() k on k.key = l.key
      union all select 3, '', k.pos, jsonb_build_object('id', 'attr-' || k.key, 'kind', 'attr', 'key', k.key, 'set', format('Nạp từ Master %s đã chọn', fold(form_name('object', t))), 'name', k.label, 'source', 'Master Data', 'type', k.data_type, 'type_name', cfg_name('type', k.data_type), 'unit', (select field_unit(v) from field_version v where v.id = k.fv), 'hint', 'Lấy từ hồ sơ Master của đối tượng được chọn') from known_fields(t) k
      union all select 4 + s.n, '', a.pos, jsonb_build_object('id', 'auto-' || a.key, 'kind', 'auto', 'key', a.key, 'set', 'Tự nạp: ' || (s.v ->> 1), 'name', auto_label(a.key), 'source', s.v ->> 1, 'hint', a.hint) from auto_list() a join jsonb_array_elements(form_names() -> 'source') with ordinality s(v, n) on s.v ->> 0 = a.source) z));
end $$;

-- ---------------------------------------------------------------- Ghi
-- p {code, title, object_type, description, copy: phien ban nguon}
create function public.qaf_form_create(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('formcfg.add_form'); c text := coalesce(upper(strip(p ->> 'code') collate "und-x-icu"), ''); ti text := norm(p ->> 'title'); t text := p ->> 'object_type'; errs jsonb := '{}'; l jsonb; s form_version; f form_version; g form; d text := strip(p ->> 'description'); k text;
begin
  perform need_core();
  if strip(p ->> 'copy') is not null then
    select v.* into s from form_version v join form_sources() x on x.id = v.id where v.id::text = p ->> 'copy';
    if s.id is null then perform refuse_fields('{"copy": "Biểu mẫu nguồn không còn dùng được."}'); end if;
  end if;
  perform 1 from core_head for update;
  if c !~ '^[A-Z0-9][A-Z0-9-]{1,29}$' then errs := errs || '{"code": "Mã biểu mẫu: 2–30 ký tự gồm A–Z, 0–9 và dấu gạch ngang."}'; elsif exists (select 1 from form where upper(form_code) = c) then errs := errs || jsonb_build_object('code', format('Mã %s đã có.', c)); end if;
  if ti is null then errs := errs || '{"title": "Tên biểu mẫu không được để trống."}'; end if;
  if form_name('object', t) is null then errs := errs || '{"object_type": "Hãy chọn loại đối tượng kiểm tra."}'; end if;
  perform refuse_fields(errs);
  if s.id is null then      -- mau trong: truong cot loi, chi tieu lay tu tieu chuan, ba dieu kien nhu bieu mau IQC phat hanh gan nhat
    l := jsonb_build_object('schema', 'form_layout.v2', 'object_type', t, 'indicator_source', 'STANDARD', 'indicators', '[]'::jsonb, 'conditions', coalesce((select by_order(v.layout -> 'conditions') from form_version v join form x on x.id = v.form_id where x.module_code = 'M02' and v.status in ('EFFECTIVE', 'SUPERSEDED') and jsonb_array_length(coalesce(v.layout -> 'conditions', '[]')) = 3 order by v.released_at desc, v.id desc limit 1), '[]'),
      'groups', jsonb_build_array(blank_group('g1', 'Thông tin chung', t, array['factory', 'package', 'received_date', 'inspection_date']), blank_group('g2', 'Thông tin lô', t, array['supplier_org', 'lot_no', 'received_qty', 'qty_uom'])));
  else
    l := layout_of(s);
    if l ->> 'object_type' <> t then      -- doi loai doi tuong: ten doi tuong va truong nap tu Master cu khong con dung
      l := l || jsonb_build_object('object_type', t, 'groups', (select jsonb_agg(x.v || jsonb_build_object('items', (select coalesce(jsonb_agg(case when i.v ->> 'key' = 'package' then i.v || '{"label": null}' else i.v end order by i.n), '[]') from jsonb_array_elements(x.v -> 'items') with ordinality i(v, n) where i.v ->> 'kind' <> 'attr')) order by x.n) from jsonb_array_elements(l -> 'groups') with ordinality x(v, n)));
    end if;
  end if;
  l := (select x.o from form_check(l || jsonb_build_object('info', jsonb_build_object('title', ti, 'description', d))) x);
  insert into form (form_code, title, module_code, description, created_by) values (c, ti, 'M02', d, me) returning * into g;
  insert into form_version (form_id, version_label, layout, created_by, contributors, note) values (g.id, 'V1', l, me, jsonb_build_array(me), 'Sao chép cấu hình từ ' || form_label(s.id)) returning * into f;
  perform audit(me, 'CREATE', 'form', c, null, jsonb_build_object('title', ti, 'module', 'M02', 'description', d));
  perform audit(me, 'CREATE', 'form_version', form_label(f.id), null, form_facts(f));
  return jsonb_build_object('id', f.id, 'text', format('Đã tạo %s ở trạng thái Nháp.', form_label(f.id)) || case when s.id is not null then ' Chỉ cấu hình được sao chép, không có phiếu hay kết quả nào.' else '' end);
exception when unique_violation or check_violation then
  get stacked diagnostics k = constraint_name; perform db_refusal(k, sqlerrm); return null;
end $$;

-- p {id, row_version, note, layout: {info, view, indicator_source, groups: [{key, title, view, items: [{kind, key, label, required, readonly, default, widget, range, view}]}], indicators: [ma], conditions: {ma dieu kien: ma chi tieu}}}
create function public.qaf_form_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('formcfg.change_formversion'); f form_version; x jsonb := coalesce(p -> 'layout', '{}'); l jsonb; c record; was jsonb;
begin
  perform need_core();
  perform 1 from core_head for update;
  select * into f from form_version where id::text = p ->> 'id' for update;
  if f.id is null then perform refuse('Không tìm thấy phiên bản biểu mẫu này.', 'NOT_FOUND'); end if;
  if f.status <> 'DRAFT' or f.layout ->> 'schema' is distinct from 'form_layout.v2' then perform refuse('Chỉ phiên bản Nháp mới sửa được. Phiên bản đã phát hành không thay đổi: hãy tạo phiên bản mới.', 'STALE'); end if;
  perform cfg_open(true, f.row_version, p ->> 'row_version');
  if exists (select 1 from jsonb_array_elements(coalesce(x -> 'groups', '[]')) g group by g ->> 'key' having count(*) > 1 or coalesce(g ->> 'key', '') !~ '^g[0-9]{1,3}$') then perform refuse('Nhóm thông tin không hợp lệ.'); end if;
  l := jsonb_build_object('schema', 'form_layout.v2', 'object_type', object_type(f), 'info', jsonb_build_object('title', x -> 'info' ->> 'title', 'description', x -> 'info' ->> 'description'), 'view', jsonb_build_object('density', x -> 'view' ->> 'density'), 'indicator_source', coalesce(x ->> 'indicator_source', ''),
    'indicators', (select coalesce(jsonb_agg(jsonb_build_object('par', z.v, 'order', z.n) order by z.n), '[]') from jsonb_array_elements_text(coalesce(x -> 'indicators', '[]')) with ordinality z(v, n)),
    'conditions', (select coalesce(jsonb_agg(jsonb_build_object('code', z.v ->> 0, 'par', x -> 'conditions' ->> (z.v ->> 0)) order by z.n), '[]') from jsonb_array_elements(form_names() -> 'condition') with ordinality z(v, n) where x -> 'conditions' ->> (z.v ->> 0) <> ''),
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('key', g.v ->> 'key', 'title', g.v ->> 'title', 'view', g.v -> 'view', 'items', (select coalesce(jsonb_agg(jsonb_build_object('kind', i.v ->> 'kind', 'key', i.v ->> 'key', 'fv', (select s.i -> 'fv' from layout_items(f.layout) s where s.id = (i.v ->> 'kind') || '-' || (i.v ->> 'key')),
        'label', coalesce(i.v ->> 'label', ''), 'required', coalesce((i.v ->> 'required')::boolean, false), 'readonly', coalesce((i.v ->> 'readonly')::boolean, false), 'default', coalesce(i.v ->> 'default', ''), 'widget', coalesce(i.v ->> 'widget', ''), 'range', jsonb_build_object('min', coalesce(i.v -> 'range' ->> 'min', ''), 'max', coalesce(i.v -> 'range' ->> 'max', '')), 'view', i.v -> 'view') order by i.n), '[]')
        from jsonb_array_elements(coalesce(g.v -> 'items', '[]')) with ordinality i(v, n))) order by g.n), '[]') from jsonb_array_elements(coalesce(x -> 'groups', '[]')) with ordinality g(v, n)));
  select * into c from form_check(l);
  was := form_facts(f);
  update form_version set layout = c.o, note = norm(p ->> 'note'), row_version = row_version + 1, contributors = case when contributors @> to_jsonb(me) then contributors else contributors || to_jsonb(me) end where id = f.id returning * into f;
  if form_facts(f) <> was then perform audit(me, 'UPDATE', 'form_version', form_label(f.id), was, form_facts(f)); end if;
  return jsonb_build_object('id', f.id, 'row_version', f.row_version, 'ready', cardinality(c.msgs) = 0, 'errors', c.errs, 'general', to_jsonb(c.general),
    'text', case when cardinality(c.msgs) = 0 then 'Đã lưu bản nháp. Cấu hình hợp lệ, có thể xem trước và nhập thử.' else 'Đã lưu bản nháp. Còn nội dung cần hoàn thiện trước khi gửi phát hành, xem bên dưới.' end);
end $$;

-- p {id, action: new | review | back | release | retire, row_version, reason}. new: tu ban dang hieu luc cua cung bieu mau; {source: true}: tu dung ban dang mo, cach duy nhat dung lai ban da ngung.
create function public.qaf_form_action(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := uid(); act text := p ->> 'action'; f form_version; o form_version; g form; why text := norm(p ->> 'reason'); msgs text[]; dst text; v_note text; l jsonb; k text; s text;
begin
  perform need_core();
  select * into f from form_version where id::text = p ->> 'id';
  if f.id is null then perform refuse('Không tìm thấy phiên bản biểu mẫu này.', 'NOT_FOUND'); end if;
  if act = 'new' then
    perform wants(has_perm(me, 'formcfg.add_formversion'));
    perform 1 from core_head for update;
    if exists (select 1 from form_version where form_id = f.form_id and status in ('DRAFT', 'REVIEW') and layout ->> 'schema' = 'form_layout.v2') then perform refuse('Đã có một phiên bản đang xử lý. Hãy hoàn tất phiên bản đó trước.'); end if;
    if coalesce((p ->> 'source')::boolean, false) then o := f; else select * into o from form_version where form_id = f.form_id and status <> 'RETIRED' order by status = 'EFFECTIVE' desc, id desc limit 1; end if;
    if o.id is null then perform refuse('Biểu mẫu này đã ngừng sử dụng. Muốn dùng lại, hãy mở phiên bản cần dùng và chọn “Tạo phiên bản mới từ bản này”.'); end if;
    l := (select x.o from form_check(layout_of(o)) x);
    if o.layout ->> 'schema' is distinct from 'form_layout.v2' then v_note := format('Chuyển cấu hình từ %s (khuôn cũ) sang Form Builder', form_label(o.id)); end if;
    insert into form_version (form_id, version_label, layout, created_by, contributors, note)
      select f.form_id, 'V' || coalesce(max((regexp_match(v.version_label, '^V(\d+)$'))[1]::integer), 0) + 1, l, me, jsonb_build_array(me), v_note from form_version v where v.form_id = f.form_id returning * into o;
    perform audit(me, 'CREATE', 'form_version', form_label(o.id), null, form_facts(o));
    return jsonb_build_object('id', o.id, 'text', format('Đã tạo %s ở trạng thái Nháp.', form_label(o.id)) || coalesce(' ' || v_note || '.', '') || ' Phiếu đã có giữ nguyên phiên bản cũ.');
  end if;
  perform 1 from core_head for update;
  select * into f from form_version where id = f.id for update;
  perform cfg_open(true, f.row_version, p ->> 'row_version');
  if act = 'review' and f.status = 'DRAFT' then perform wants(has_perm(me, 'formcfg.change_formversion')); dst := 'REVIEW';
  elsif act = 'back' and f.status = 'REVIEW' then perform wants(has_perm(me, 'formcfg.release_form') or has_perm(me, 'formcfg.change_formversion')); dst := 'DRAFT';
  elsif act = 'retire' and f.status in ('DRAFT', 'EFFECTIVE') then
    perform wants(has_perm(me, 'formcfg.release_form') or f.status = 'DRAFT' and has_perm(me, 'formcfg.change_formversion')); dst := 'RETIRED';
    if why is null then perform refuse('Ngừng sử dụng: bắt buộc ghi lý do.'); end if;
  elsif act = 'release' and f.status = 'REVIEW' then
    perform wants(has_perm(me, 'formcfg.release_form')); dst := 'EFFECTIVE';
    if cfg_self(me, f.created_by, f.contributors) then perform refuse('Bạn đã soạn hoặc sửa phiên bản này nên không được tự phát hành. Cần người khác thực hiện.', 'NOT_ALLOWED'); end if;
  else perform refuse('Không thực hiện được thao tác này ở trạng thái hiện tại. Hãy tải lại trang.', 'STALE'); end if;
  if act in ('review', 'release') then
    msgs := form_problems(f);
    perform refuse_all(array(select case act when 'release' then 'Chặn phát hành: ' else '' end || z.x from unnest(msgs) with ordinality z(x, n) order by z.n));
  end if;
  if act = 'release' then
    for o in select * from form_version where form_id = f.form_id and status = 'EFFECTIVE' for update loop
      update form_version set status = 'SUPERSEDED', row_version = row_version + 1 where id = o.id;
      perform audit(me, 'STATUS', 'form_version', form_label(o.id), '{"status": "EFFECTIVE"}', '{"status": "SUPERSEDED"}');
    end loop;
    s := encode(sha256(convert_to(canon(f.layout), 'UTF8')), 'hex');
    select * into g from form where id = f.form_id for update; l := f.layout -> 'info';
    if (g.title, g.description) is distinct from (l ->> 'title', l ->> 'description') then
      perform audit(me, 'UPDATE', 'form', g.form_code, jsonb_build_object('title', g.title, 'description', g.description), l);
      update form set title = l ->> 'title', description = l ->> 'description' where id = g.id;
    end if;
  end if;
  update form_version set status = dst, row_version = row_version + 1, released_by = case act when 'release' then me else released_by end, released_at = case act when 'release' then clock_timestamp() else released_at end, effective_from = case act when 'release' then coalesce(effective_from, today()) else effective_from end,
    config_sha256 = coalesce(s, config_sha256) where id = f.id;
  perform audit(me, 'STATUS', 'form_version', form_label(f.id), jsonb_build_object('status', f.status), jsonb_build_object('status', dst) || case when why is not null then jsonb_build_object('reason', why) else '{}' end || case when s is not null then jsonb_build_object('config_sha256', s) else '{}' end);
  return jsonb_build_object('id', f.id, 'text', format('%s: %s → %s.', form_label(f.id), form_name('status', f.status), form_name('status', dst)) || case dst when 'EFFECTIVE' then ' Phiếu mới sẽ dùng phiên bản này; phiếu đã có không thay đổi.' when 'RETIRED' then ' Không lập phiếu mới bằng phiên bản này được nữa; phiếu đã có và lịch sử được giữ nguyên.' else '' end);
exception when unique_violation or check_violation then
  get stacked diagnostics k = constraint_name; perform db_refusal(k, sqlerrm); return null;
end $$;

-- ---------------------------------------------------------------- Nhap thu
-- Trang phieu tach khoi kiem tra quyen xem phieu, de nhap thu dung lai nguyen trang nay.
create function qaf.record_page(u integer, p_id bigint, p_trial boolean) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare r iqc_record; f form_version; o iqc_record; fl jsonb; e boolean; v standard_set_version; stop text[]; s record; notes text[] := '{}'; v_notice text;
begin
  select * into r from iqc_record where id = p_id;
  if r.id is null then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  if r.data_use <> data_use_now() and not (data_use_now() = 'OFFICIAL' and r.data_use = 'UAT' and has_perm(u, 'iqc.view_uat_records')) then perform refuse('Bạn không có quyền xem phiếu này.', 'NOT_ALLOWED'); end if;
  select * into f from form_version where id = r.form_version_id; select * into v from standard_set_version where id = r.standard_set_version_id;
  fl := case when p_trial then (select jsonb_object_agg(k, k = 'editable') from jsonb_object_keys(record_flags(u, r)) k) else record_flags(u, r) end; e := (fl ->> 'editable')::boolean;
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
    'flags', fl, 'why', case when p_trial then '' else why_not(u, r) end, 'stop', to_jsonb(coalesce(stop, '{}')), 'warnings', to_jsonb(warnings(r, f)), 'notes', to_jsonb(notes), 'std_notice', v_notice, 'std_misfit', case when is_open(r.status) then standard_misfit(r) end,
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
create or replace function public.qaf_record(p_id bigint) returns jsonb language sql stable security definer set search_path to qaf, pg_temp as $$ select record_page(need('iqc.view_iqcrecord'), p_id, false) $$;

-- p {id}: danh sach de chon. {id, fields: {factory, package, ...}, extra, lots, units, samples, conds}: chay mot phieu that qua dung bo quy tac chinh thuc roi hoan tac het; khong giu gi, khong dung so phieu nao.
create function public.qaf_form_trial(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  me integer := need('formcfg.view_form'); f form_version; t text; msgs text[]; out_ jsonb; wrong jsonb := '[]'; fl jsonb := coalesce(p -> 'fields', '{}'); fac master_item; obj master_item; r iqc_record; o iqc_record; h record; x record; l record; un record; c record; raw jsonb; vals jsonb;
  samples jsonb := '{}'; conds jsonb; errs text[] := '{}';
begin
  select * into f from form_version where id::text = p ->> 'id';
  if f.id is null then perform refuse('Không tìm thấy phiên bản biểu mẫu này.', 'NOT_FOUND'); end if;
  if f.layout ->> 'schema' is distinct from 'form_layout.v2' then perform refuse('Khuôn biểu mẫu cũ không nhập thử được. Hãy tạo phiên bản mới.'); end if;
  if f.status in ('DRAFT', 'REVIEW') then
    msgs := (select z.msgs from form_check(f.layout) z);
    perform refuse_all(array(select 'Chưa nhập thử được: ' || z.v from unnest(msgs) with ordinality z(v, n) order by z.n));
  end if;
  t := object_type(f);
  if strip(fl ->> 'package') is null then
    return jsonb_build_object('id', f.id, 'name', form_label(f.id), 'title', form_title(f), 'object', form_name('object', t), 'factories', (select coalesce(jsonb_agg(jsonb_build_array(m.id::text, m.name) order by m.master_code collate "C"), '[]') from master_item m where m.type_prefix = 'FAC' and m.status = 'ACTIVE'),
      'objects', (select coalesce(jsonb_agg(jsonb_build_array(m.id::text, m.master_code || ' — ' || m.name) order by m.master_code collate "C"), '[]') from master_item m where m.type_prefix = t and m.status = 'ACTIVE'),
      'pick', (select m.id::text from master_item m where m.type_prefix = t and m.status = 'ACTIVE' order by exists (select 1 from standard_scope s where s.released and s.object_id = m.id) desc, m.master_code collate "C" desc limit 1));
  end if;
  select * into fac from master_item m where m.id::text = fl ->> 'factory' and m.type_prefix = 'FAC' and m.status = 'ACTIVE';
  select * into obj from master_item m where m.id::text = fl ->> 'package' and m.type_prefix = t and m.status = 'ACTIVE';
  if fac.id is null or obj.id is null then perform refuse(format('Hãy chọn nhà máy và %s đang sử dụng (biểu mẫu %s dùng cho %s).', object_word(t), (select form_code from form where id = f.form_id), object_word(t))); end if;
  begin
    insert into iqc_record (record_code, form_version_id, factory_id, package_id, received_date, inspection_date, status, created_by, updated_by, lot_schema)
    values (format('IQC-%s-%s', to_char(today(), 'YYYYMMDD'), lpad((select no_to from db_setting)::text, 6, '0')), f.id, fac.id, obj.id, today(), today(), 'DRAFT', me, me, 'lots.v1') returning * into r;
    select coalesce(jsonb_object_agg(i.key, case when k.kind = 'FK' and i.key not in ('factory', 'package') then coalesce((select m.id::text from master_item m where m.master_code = i.dflt and m.status = 'ACTIVE'), '') else i.dflt end), '{}')
      into raw from form_items(f) i join core_fields() k on k.key = i.key where i.kind = 'field' and i.dflt is not null;
    select coalesce(jsonb_object_agg(b.key, b.dflt), '{}') into vals from business_fields(f) b where b.dflt is not null;
    select * into h from parse_header(r, f, raw, false); r := h.r;
    r.extra := with_values(null, vals);
    update iqc_record z set received_date = coalesce(r.received_date, z.received_date), received_time = r.received_time, received_qty = r.received_qty, qty_uom_id = r.qty_uom_id, supplier_org_id = r.supplier_org_id, manufacturer_org_id = r.manufacturer_org_id, inspection_date = r.inspection_date,
      production_date = r.production_date, coa_no = r.coa_no, coa_issue_date = r.coa_issue_date, lot_no = r.lot_no, container_no = r.container_no, lid_manufacturer_org_id = r.lid_manufacturer_org_id, lid_supplier_org_id = r.lid_supplier_org_id, lid_lot_no = r.lid_lot_no, note = r.note, extra = r.extra where z.id = r.id;
    perform rebuild(r.id);                       -- nhu luc tao phieu: khi o vua nhap lam mat tieu chuan thi ke hoach mau va gia tri da go van con tren man hinh
    select * into o from iqc_record where id = r.id; r.standard_set_version_id := o.standard_set_version_id; r.std_state := o.std_state; r.rule_version := o.rule_version;
    select * into h from parse_header(r, f, fl - 'factory' - 'package', false); r := h.r;
    select * into x from parse_extra(f, vals, coalesce(p -> 'extra', '{}'));
    r.extra := with_values(null, x.vals); errs := h.errs || x.errs;
    select * into l from parse_lots(r.id, jsonb_build_object('rows', (select coalesce(jsonb_agg(z.v - 'id' order by z.n), '[]') from jsonb_array_elements(coalesce(p -> 'lots' -> 'rows', '[]')) with ordinality z(v, n))));
    if cardinality(l.errs) = 0 then perform store_lots(r.id, l.wanted, l.gone); r := summarize_lots(r); end if;
    select * into un from parse_units(p -> 'units'); errs := errs || l.errs || un.errs;
    update iqc_record z set received_date = coalesce(r.received_date, z.received_date), received_time = r.received_time, received_qty = r.received_qty, qty_uom_id = r.qty_uom_id, supplier_org_id = r.supplier_org_id, manufacturer_org_id = r.manufacturer_org_id, inspection_date = r.inspection_date,
      production_date = r.production_date, coa_no = r.coa_no, coa_issue_date = r.coa_issue_date, lot_no = r.lot_no, container_no = r.container_no, lid_manufacturer_org_id = r.lid_manufacturer_org_id, lid_supplier_org_id = r.lid_supplier_org_id, lid_lot_no = r.lid_lot_no, note = r.note, extra = r.extra where z.id = r.id;
    perform rebuild(r.id, o, null, null, un.units, true);
    for c in select a.indicator_id, m.name, k.key::integer as no, k.value as raw, e.error, s.id is not null as has_line from iqc_sampling_applied a join iqc_indicator_result i on i.record_id = a.record_id and i.indicator_id = a.indicator_id join master_item m on m.id = a.indicator_id
        cross join lateral jsonb_each_text(coalesce(p -> 'samples' -> a.indicator_id::text, '{}')) k left join standard_line s on s.id = a.standard_line_id cross join lateral eval_cell(s, k.value, null, null, null) e
        where a.record_id = r.id and k.key ~ '^[0-9]{1,6}$' and k.key::integer between 1 and a.sample_n order by i.display_order, i.id, 3 loop
      if c.error is not null and c.has_line then wrong := wrong || jsonb_build_array(jsonb_build_array(c.indicator_id, c.no, c.raw)); errs := errs || format('%s — mẫu %s: %s', c.name, c.no, c.error);
      else samples := jsonb_set(samples, array[c.indicator_id::text], coalesce(samples -> c.indicator_id::text, '{}') || jsonb_build_object(c.no, c.raw)); end if;
    end loop;
    select coalesce(jsonb_object_agg(z.key, z.value), '{}') into conds from jsonb_each_text(coalesce(p -> 'conds', '{}')) z where z.value in ('PASS', 'FAIL', 'NA');
    perform rebuild(r.id, null, samples, conds, un.units, true);
    out_ := record_page(me, r.id, true);
    raise exception using errcode = 'QTEST', message = 'nhap thu xong';
  exception when sqlstate 'QTEST' then null;                   -- moi thu da hoan tac; bien van giu ket qua
  end;
  -- Nhap thu khong thuoc nha may nao: hien du cac nha may.
  out_ := out_ || jsonb_build_object('trial', f.id, 'errors', to_jsonb(errs), 'wrong', wrong, 'code', '(nhập thử)', 'groups', (select jsonb_agg(g.v || jsonb_build_object('cells', (select jsonb_agg(case when k.v ->> 'key' = 'factory' then k.v || jsonb_build_object('ro', false, 'hint', '', 'options',
      (select jsonb_agg(jsonb_build_array(m.id::text, m.name) order by m.master_code collate "C") from master_item m where m.type_prefix = 'FAC' and m.status = 'ACTIVE')) when k.v ->> 'kind' = 'auto' and k.v ->> 'key' = 'record_code' then k.v || '{"text": "(nhập thử)"}' else k.v end order by k.n) from jsonb_array_elements(g.v -> 'cells') with ordinality k(v, n))) order by g.n)
    from jsonb_array_elements(out_ -> 'groups') with ordinality g(v, n)));
  return out_;
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_forms', 'qaf_form', 'qaf_form_use', 'qaf_form_form', 'qaf_form_create', 'qaf_form_save', 'qaf_form_action', 'qaf_form_trial'] loop
    execute format('revoke all on function public.%I(jsonb) from public, anon; grant execute on function public.%I(jsonb) to authenticated;', f, f);
  end loop;
end $$;
revoke all on function public.qaf_record(bigint) from public, anon; grant execute on function public.qaf_record(bigint) to authenticated;
