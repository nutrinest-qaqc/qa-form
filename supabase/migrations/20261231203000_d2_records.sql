-- D2 phan 4a: tao va luu phieu. Quy tac va cau tra loi giong ban tren may; phan nao cua bieu mau deu doc tu cau hinh, khong viet rieng cho bieu mau nao.

-- ---------------------------------------------------------------- Viec nho dung chung
create function qaf.today() returns date language sql stable set search_path to '' as $$ select (now() at time zone 'Asia/Ho_Chi_Minh')::date $$;
create function qaf.is_real() returns boolean language sql stable set search_path to qaf, pg_temp as $$ select exists (select 1 from qaf_environment where environment = 'REAL') $$;
create function qaf.dmy(d date) returns text language sql immutable set search_path to '' as $$ select to_char(d, 'DD/MM/YYYY') $$;
create function qaf.sha(j jsonb) returns text language sql immutable set search_path to '' as $$ select encode(sha256(convert_to(j::text, 'UTF8')), 'hex') $$;

-- Bo khoang trang hai dau; squash: moi khoang trang con mot dau cach. Rong thi la null.
create function qaf.strip(v text) returns text language sql immutable set search_path to '' as $$
  select nullif(regexp_replace(v, '^[\s\u00a0\u2000-\u200a\u202f\u3000]+|[\s\u00a0\u2000-\u200a\u202f\u3000]+$', '', 'g'), '') $$;
create function qaf.squash(v text) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select strip(regexp_replace(v, '[\s\u00a0\u2000-\u200a\u202f\u3000]+', ' ', 'g')) $$;

create function qaf.refuse_all(p_errors text[]) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin if cardinality(p_errors) > 0 then perform refuse(array_to_string(p_errors, E'\n'), 'REFUSED', to_jsonb(p_errors)); end if; end $$;
-- Hoi truoc khi lam: chua ghi gi cho den khi nguoi dung chon mot trong p_choices.
create function qaf.ask(p_messages text[], p_choices text[]) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin perform refuse(array_to_string(p_messages, E'\n'), 'NEED_CONFIRM', jsonb_build_object('messages', to_jsonb(p_messages), 'choices', to_jsonb(p_choices))); end $$;

create function qaf.record_label(p_code text, p_revision integer) returns text language sql immutable set search_path to '' as $$
  select p_code || ' R' || lpad(p_revision::text, greatest(2, length(p_revision::text)), '0') $$;
create function qaf.status_name(s text) returns text language sql immutable set search_path to '' as $$
  select case s when 'DRAFT' then 'Nháp' when 'SUBMITTED' then 'Đã nộp' when 'CHECKED' then 'Đã giám sát' when 'RETURNED' then 'Bị trả lại' when 'APPROVED' then 'Đã phê duyệt'
    when 'REOPENED' then 'Mở lại' when 'SUPERSEDED' then 'Đã thay thế' when 'CANCELLED' then 'Đã hủy' else s end $$;
create function qaf.conclusion_name(s text) returns text language sql immutable set search_path to '' as $$
  select case s when 'ACCEPT' then 'Đạt' when 'CONDITIONAL' then 'Tạm chấp nhận' when 'PARTIAL' then 'Tạm chấp nhận một phần' when 'REJECT' then 'Không đạt' end $$;
create function qaf.object_word(p_type text) returns text language sql immutable set search_path to '' as $$ select case p_type when 'MAT' then 'nguyên liệu' else 'bao bì' end $$;
create function qaf.editable(s text) returns boolean language sql immutable set search_path to '' as $$ select s in ('DRAFT', 'RETURNED', 'REOPENED') $$;
create function qaf.is_open(s text) returns boolean language sql immutable set search_path to '' as $$ select s in ('DRAFT', 'SUBMITTED', 'CHECKED', 'RETURNED', 'REOPENED') $$;

-- '28/12/2026' hoac '2026-12-28'. Ngay sai khong bao gio duoc doan hay bo qua.
create function qaf.parse_day(p_raw text, out d date, out error text) language plpgsql immutable set search_path to qaf, pg_temp as $$
declare t text := strip(p_raw); m text[]; y integer;
begin
  if t is null then return; end if;
  m := regexp_match(t, '^([0-9]{1,2})/([0-9]{1,2})/([0-9]{4})$');
  if m is null then
    m := regexp_match(t, '^([0-9]{4})-([0-9]{2})-([0-9]{2})$');
    if m is not null then m := array[m[3], m[2], m[1]]; end if;
  end if;
  y := m[3]::integer;
  if y between 1900 and 2199 then d := make_date(y, m[2]::integer, m[1]::integer);
  else error := 'ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026)'; end if;
exception when datetime_field_overflow then error := 'ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026)';
end $$;
create function qaf.parse_clock(p_raw text) returns time language sql immutable set search_path to '' as $$   -- null: khong hop le
  select case when left(p_raw, 5) ~ '^([01]?[0-9]|2[0-3]):[0-5]?[0-9]$' then make_time(split_part(left(p_raw, 5), ':', 1)::integer, split_part(left(p_raw, 5), ':', 2)::integer, 0) end $$;

-- ---------------------------------------------------------------- Bieu mau
-- Truong loi cua phieu: cot rieng trong iqc_record. org: vai tro chap nhan cua nha cung cap, nha san xuat.
create function qaf.core_fields() returns table (key text, label text, kind text, prefix text, org text[], pos integer) language sql immutable set search_path to '' as $$
  values ('factory', 'Nhà máy', 'FK', 'FAC', null::text[], 1), ('received_date', 'Ngày nhận', 'DATE', null, null, 2), ('received_time', 'Thời gian', 'TIME', null, null, 3),
    ('package', 'Tên nguyên vật liệu (bao bì)', 'FK', 'PKG', null, 4), ('received_qty', 'Số lượng', 'QTY', null, null, 5), ('qty_uom', 'Đơn vị', 'FK', 'UOM', null, 6),
    ('supplier_org', 'Nhà cung cấp', 'FK', 'ORG', array['SUPPLIER', 'BOTH'], 7), ('manufacturer_org', 'Nhà sản xuất', 'FK', 'ORG', array['MANUFACTURER', 'BOTH'], 8),
    ('inspection_date', 'Ngày kiểm tra', 'DATE', null, null, 9), ('production_date', 'Ngày sản xuất', 'DATE', null, null, 10), ('coa_no', 'COA số', 'TEXT', null, null, 11),
    ('coa_issue_date', 'Ngày phát hành COA', 'DATE', null, null, 12), ('lot_no', 'Lô/lot/batch', 'TEXT', null, null, 13), ('container_no', 'Số Cont', 'TEXT', null, null, 14),
    ('lid_manufacturer_org', 'Nắp — nhà sản xuất', 'FK', 'ORG', array['MANUFACTURER', 'BOTH'], 15), ('lid_supplier_org', 'Nắp — nhà cung cấp', 'FK', 'ORG', array['SUPPLIER', 'BOTH'], 16),
    ('lid_lot_no', 'Nắp — lô/lot', 'TEXT', null, null, 17), ('note', 'Ghi chú', 'TEXT', null, null, 18)
$$;
create function qaf.object_type(f qaf.form_version) returns text language sql immutable set search_path to '' as $$ select coalesce(nullif(f.layout ->> 'object_type', ''), 'PKG') $$;

-- Cac o cua bieu mau. Bieu mau phat hanh truoc UP02 (form_layout.v1) co mot trang co dinh, doc nhu cau hinh moi.
create function qaf.form_items(f qaf.form_version) returns table (pos bigint, kind text, key text, fv bigint, label text, required boolean, readonly boolean, dflt text, dflt_json jsonb, widget text, rng jsonb)
language sql stable set search_path to qaf, pg_temp as $$
  select row_number() over (order by g.n, i.n), i.v ->> 'kind', i.v ->> 'key', (i.v ->> 'fv')::bigint, nullif(i.v ->> 'label', ''), coalesce((i.v ->> 'required')::boolean, false), coalesce((i.v ->> 'readonly')::boolean, false),
         nullif(i.v ->> 'default', ''), nullif(i.v -> 'default', 'null'), i.v ->> 'widget', case when jsonb_typeof(i.v -> 'range') = 'object' then i.v -> 'range' else '{}' end
    from jsonb_array_elements(coalesce(f.layout -> 'groups', '[]')) with ordinality g(v, n) cross join lateral jsonb_array_elements(coalesce(g.v -> 'items', '[]')) with ordinality i(v, n)
   where f.layout ->> 'schema' = 'form_layout.v2'
  union all
  select c.pos, 'field', c.key, v.id, case when c.key = 'package' then v.label end, c.key in ('factory', 'package', 'received_date', 'inspection_date', 'received_qty', 'qty_uom', 'supplier_org', 'lot_no'), false, null, null, v.widget, '{}'
    from core_fields() c left join field_library b on b.field_key = c.key and b.status = 'ACTIVE' left join field_version v on v.field_id = b.id and v.status = 'EFFECTIVE'
   where f.layout ->> 'schema' is distinct from 'form_layout.v2' and c.key <> 'note'
$$;

-- Ten cac truong loi nhu bieu mau nay hien.
create function qaf.form_labels(f qaf.form_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_object_agg(c.key, coalesce(i.label, case when c.key = 'package' then case object_type(f) when 'MAT' then 'Nguyên liệu' when 'PKG' then 'Bao bì' end end, c.label))
    from core_fields() c left join form_items(f) i on i.kind = 'field' and i.key = c.key
$$;

-- Truong nghiep vu nguoi dung nhap, kem phien ban thu vien da ghim trong bieu mau.
create function qaf.business_fields(f qaf.form_version) returns table (pos bigint, key text, label text, required boolean, locked boolean, retired boolean, dflt jsonb, data_type text, widget text, decimals integer, options jsonb, rules jsonb, master_type text, unit text)
language sql stable set search_path to qaf, pg_temp as $$
  select i.pos, i.key, coalesce(i.label, v.label), i.required, i.readonly or b.status = 'RETIRED', b.status = 'RETIRED', i.dflt_json, b.data_type, i.widget, v.decimals, v.options, v.validation || i.rng, v.master_type,
         coalesce(nullif(u.attrs ->> 'symbol', ''), u.name, '')
    from form_items(f) i join field_version v on v.id = i.fv join field_library b on b.id = v.field_id left join master_item u on u.id = v.uom_id
   where i.kind = 'field' and not exists (select 1 from core_fields() c where c.key = i.key)
$$;

-- Mot noi duy nhat kiem gia tri theo truong thu vien. val null va error null: de trong.
create function qaf.clean_value(p_type text, p_widget text, p_decimals integer, p_options jsonb, p_rules jsonb, p_master text, p_raw text, out val jsonb, out error text)
language plpgsql stable set search_path to qaf, pg_temp as $$
declare t text := strip(normalize(p_raw, NFC)); q numeric; o record; d record; c time; s jsonb := coalesce(p_rules, '{}');
begin
  if t is null then return; end if;
  if p_type in ('text', 'longtext') then
    if p_type = 'text' and position(E'\n' in t) > 0 and p_widget is distinct from 'textarea' then error := 'Chỉ nhận văn bản một dòng.';
    elsif t ~ '[\u0001-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]' then error := 'Có ký tự điều khiển không hợp lệ.';
    elsif length(t) < nullif((s ->> 'min_length')::integer, 0) then error := format('Ít nhất %s ký tự.', s ->> 'min_length');
    elsif length(t) > nullif((s ->> 'max_length')::integer, 0) then error := format('Nhiều nhất %s ký tự.', s ->> 'max_length');
    else val := to_jsonb(t); end if;
  elsif p_type in ('int', 'decimal') then
    if p_type = 'int' and t !~ '^-?[0-9]{1,15}$' then error := 'Chỉ nhận số nguyên (ví dụ 12).'; return; end if;
    if p_type = 'decimal' and t !~ '^-?[0-9]{1,12}([.,][0-9]{1,12})?$' then error := 'Chỉ nhận số hợp lệ (ví dụ 12.5).'; return; end if;
    q := trim_scale(replace(t, ',', '.')::numeric);
    if p_type = 'decimal' and scale(q) > p_decimals then error := format('Tối đa %s chữ số thập phân (hệ thống không tự làm tròn).', p_decimals);
    elsif q < (s ->> 'min')::numeric then error := format('Không nhỏ hơn %s.', s ->> 'min');
    elsif q > (s ->> 'max')::numeric then error := format('Không lớn hơn %s.', s ->> 'max');
    else val := case when p_type = 'int' then to_jsonb(q::bigint) else to_jsonb(num(q)) end; end if;
  elsif p_type = 'date' then
    select * into d from parse_day(t);
    if d.error is not null then error := 'Ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026).';
    elsif d.d < (s ->> 'min')::date then error := format('Không trước ngày %s.', dmy((s ->> 'min')::date));
    elsif d.d > (s ->> 'max')::date then error := format('Không sau ngày %s.', dmy((s ->> 'max')::date));
    else val := to_jsonb(d.d); end if;
  elsif p_type = 'time' then
    c := parse_clock(t);
    if c is null then error := 'Giờ không hợp lệ (giờ:phút).'; else val := to_jsonb(to_char(c, 'HH24:MI')); end if;
  elsif p_type = 'pass_fail' then
    if t in ('PASS', 'FAIL') then val := to_jsonb(t); else error := 'Chỉ nhận Đạt hoặc Không đạt.'; end if;
  elsif p_type = 'enum' then
    select x.v into o from jsonb_array_elements(p_options) x(v) where x.v ->> 'code' = t limit 1;
    if not found then error := 'Lựa chọn không có trong danh sách.';
    elsif not coalesce((o.v ->> 'active')::boolean, true) then error := 'Lựa chọn này đã ngừng dùng.';
    else val := to_jsonb(t); end if;
  elsif p_type = 'master_ref' then
    select m.master_code, m.type_prefix, m.status into o from master_item m where m.master_code = t;
    if not found or o.type_prefix is distinct from p_master then error := format('Không có bản ghi này trong Master Data loại %s.', p_master);
    elsif o.status <> 'ACTIVE' then error := format('%s không còn được sử dụng.', t);
    else val := to_jsonb(t); end if;
  else error := 'Kiểu dữ liệu chưa được hỗ trợ.';
  end if;
end $$;

-- Lua chon, lien ket da luu ma nay ngung dung van doc duoc.
create function qaf.keeps_meaning(p_type text, p_options jsonb, p_master text, v jsonb) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select case p_type when 'enum' then exists (select 1 from jsonb_array_elements(p_options) x where x -> 'code' = v)
                     when 'master_ref' then exists (select 1 from master_item m where m.master_code = v #>> '{}' and m.type_prefix = p_master) else false end $$;

create function qaf.record_values(p_extra jsonb) returns jsonb language sql immutable set search_path to '' as $$
  select case when jsonb_typeof(p_extra -> 'values') = 'object' then p_extra -> 'values' else '{}' end $$;
-- Bieu mau khong co truong nghiep vu thi khong ghi gi.
create function qaf.with_values(p_extra jsonb, p_values jsonb) returns jsonb language sql immutable set search_path to '' as $$
  select case when p_values <> '{}' or p_extra <> '{}' then coalesce(p_extra, '{}') || jsonb_build_object('schema', 'record_extra.v1', 'values', p_values) end $$;

-- O bat buoc con trong van duoc luu nhap; chi hoi khi nop.
create function qaf.parse_extra(f qaf.form_version, p_stored jsonb, p jsonb, out vals jsonb, out errs text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare b record; c record; cur jsonb; t text; v jsonb;
begin
  vals := p_stored; errs := '{}';
  for b in select * from business_fields(f) order by pos loop
    cur := nullif(p_stored -> b.key, 'null');
    if b.locked then v := case when cur is not null or b.retired then cur else b.dflt end;
    else
      t := strip(case when p ? b.key then p ->> b.key else cur #>> '{}' end);
      select * into c from clean_value(b.data_type, b.widget, b.decimals, b.options, b.rules, b.master_type, t);
      v := c.val;
      if c.error is not null then
        if t = cur #>> '{}' then v := cur;                                     -- gia tri da luu, khong ai go lai
        else errs := errs || (b.label || ': ' || c.error); end if;
      end if;
    end if;
    vals := vals || jsonb_build_object(b.key, v);
  end loop;
end $$;

-- ---------------------------------------------------------------- Phan dau phieu
-- Don vi da lien ket voi doi tuong hom nay; null: chua co quan he nao duoc xac nhan.
create function qaf.linked(p_object bigint, p_side text) returns bigint[] language sql stable set search_path to qaf, pg_temp as $$
  select array_agg(distinct x.to_item_id) from master_relation x join master_item m on m.id = x.from_item_id
   where x.from_item_id = p_object and x.relation_type = m.type_prefix || '_' || p_side and x.valid_from <= today() and (x.valid_to is null or x.valid_to >= today()) $$;

create function qaf.lots_complete(p_record bigint) returns boolean language sql stable set search_path to qaf, pg_temp as $$   -- moi dong du so luong va cung don vi, nen cong duoc
  select count(*) > 0 and count(*) = count(lot_qty) and count(*) = count(qty_uom_id) and count(distinct qty_uom_id) = 1 from iqc_record_lot where record_id = p_record $$;

-- p {truong: chu da go}; o khong gui thi giu gia tri dang luu. Bat buoc hay khong chi xet khi nop.
-- unlinked: nha cung cap, nha san xuat khong con hop sau khi doi doi tuong (p_ask: la cau hoi, khong phai loi).
create function qaf.parse_header(inout r qaf.iqc_record, f qaf.form_version, p jsonb, p_ask boolean, out errs text[], out unlinked text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare
  o iqc_record := r; j jsonb := to_jsonb(r); names jsonb := form_labels(f); given text[]; c record; m record; d record; t text; tm time; q numeric; cur bigint; pick bigint; ids bigint[]; chosen record;
begin
  errs := '{}'; unlinked := '{}';
  given := array(select x.key from core_fields() x where p ? x.key and (x.key = 'note' or exists (select 1 from form_items(f) i where i.kind = 'field' and i.key = x.key))
    and not (r.lot_schema is not null and (x.key in ('production_date', 'lot_no') or x.key in ('received_qty', 'qty_uom') and lots_complete(r.id))));   -- nhung o nay la tong hop cua cac dong lo
  for c in select * from core_fields() x where x.key = any(given) order by case x.kind when 'DATE' then 1 when 'TIME' then 2 when 'TEXT' then 3 when 'QTY' then 4 else 5 end,
             array_position(array['received_date', 'inspection_date', 'production_date', 'coa_issue_date', 'factory', 'package', 'qty_uom', 'supplier_org', 'manufacturer_org', 'lid_manufacturer_org', 'lid_supplier_org'], x.key), x.pos loop
    t := strip(p ->> c.key);
    if c.kind = 'DATE' then
      select * into d from parse_day(t);
      if d.error is not null then errs := errs || format('%s: %s.', names ->> c.key, d.error); end if;
      j := j || jsonb_build_object(c.key, d.d);
    elsif c.kind = 'TIME' then
      tm := parse_clock(t);
      if t is not null and tm is null then errs := errs || 'Thời gian: không hợp lệ (giờ:phút).'::text; else j := j || jsonb_build_object(c.key, tm); end if;
    elsif c.kind = 'TEXT' then j := j || jsonb_build_object(c.key, squash(t));
    elsif c.kind = 'QTY' then
      if t is null then j := j || jsonb_build_object(c.key, null);
      elsif t !~ '^[0-9]+([.,][0-9]+)?$' or length(t) > 60 then errs := errs || 'Số lượng: chỉ nhận số hợp lệ lớn hơn 0.'::text;
      else
        q := replace(t, ',', '.')::numeric;
        if round(q, 4) <= 0 or q >= 1e13 then errs := errs || 'Số lượng phải lớn hơn 0.'::text; else j := j || jsonb_build_object(c.key, round(q, 4)); end if;
      end if;
    elsif t is null then
      if c.key in ('factory', 'package') then errs := errs || format('%s: không được để trống.', names ->> c.key); else j := j || jsonb_build_object(c.key || '_id', null); end if;
    elsif t !~ '^[0-9]+$' then errs := errs || format('%s: lựa chọn không hợp lệ.', names ->> c.key);
    else
      cur := (j ->> (c.key || '_id'))::bigint;
      select x.* into m from master_item x where length(t) < 19 and x.id = case when length(t) < 19 then t::bigint end;
      if m.id is null or m.type_prefix <> (case c.key when 'package' then object_type(f) else c.prefix end) then errs := errs || format('%s: không có trong Master Data.', names ->> c.key);
      elsif m.id is distinct from cur and m.status <> 'ACTIVE' then errs := errs || format('%s: %s không còn được sử dụng.', names ->> c.key, m.master_code);
      elsif m.id is distinct from cur and coalesce(m.attrs ->> 'org_role', '') <> all(c.org) then errs := errs || format('%s: %s không có vai trò phù hợp.', names ->> c.key, m.master_code);
      else j := j || jsonb_build_object(c.key || '_id', m.id); end if;
    end if;
  end loop;
  r := jsonb_populate_record(o, j);
  if r.received_date is null then errs := errs || 'Ngày nhận: không được để trống.'::text;
  elsif r.received_date > today() then errs := errs || 'Ngày nhận không được ở tương lai.'::text; end if;
  if r.inspection_date < r.received_date then errs := errs || 'Ngày kiểm tra không được trước ngày nhận.'::text; end if;
  for c in select x.key, case x.key when 'supplier_org' then 'SUPPLIER' else 'MANUFACTURER' end as side from core_fields() x where x.key in ('supplier_org', 'manufacturer_org') order by x.pos loop
    pick := case c.key when 'supplier_org' then r.supplier_org_id else r.manufacturer_org_id end; cur := case c.key when 'supplier_org' then o.supplier_org_id else o.manufacturer_org_id end;
    if pick is null then continue; end if;
    ids := linked(r.package_id, c.side);
    if ids is null then
      if is_real() then errs := errs || format('%s: đối tượng chưa có quan hệ đã xác nhận trong Master Data nên không dùng được trong môi trường REAL.', names ->> c.key); end if;
    elsif pick <> all(ids) then
      if p_ask and r.package_id <> o.package_id and pick = cur then unlinked := unlinked || c.key;
      else
        select x.master_code into chosen from master_item x where x.id = pick;
        errs := errs || format('%s: %s chưa được liên kết với %s này (mục Liên kết bao bì).', names ->> c.key, chosen.master_code, object_word(object_type(f)));
      end if;
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- Dong lo
-- So lo tu dong la ngay san xuat ddmmyy, khong go tay. Cac lo cua mot phieu kiem tra chung: mot ke hoach lay mau, mot ket luan (QD229).
create function qaf.lot_words(l qaf.iqc_record_lot) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select case when l.production_date is null then 'chưa có ngày sản xuất' else format('%s (%s)', dmy(l.production_date), l.auto_lot) end || case when l.manufacturer_lot is not null then ' · lô NSX ' || l.manufacturer_lot else '' end $$;

-- p {rows: [{n, id, pd, auto, ml, qty, uom, exp}], del: [id]}. Dong da luu ma khong gui va khong xoa la loi: thong tin lo khong bi bo am tham.
create function qaf.parse_lots(p_record bigint, p jsonb, out wanted jsonb, out gone bigint[], out errs text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare w record; l iqc_record_lot; d record; name text; q text; u master_item; x record; used bigint[] := '{}'; v_id text; lost text;
begin
  wanted := '[]'; errs := '{}';
  gone := array(select e.v::bigint from jsonb_array_elements_text(coalesce(p -> 'del', '[]')) e(v) join iqc_record_lot s on s.id::text = e.v where s.record_id = p_record);
  for w in select e.v, (e.v ->> 'n')::integer as n, row_number() over (order by (e.v ->> 'n')::integer) as pos from jsonb_array_elements(coalesce(p -> 'rows', '[]')) e(v) order by 2 loop
    name := 'Dòng lô ' || w.pos; v_id := strip(w.v ->> 'id'); l := null;
    if v_id is not null then
      select * into l from iqc_record_lot s where s.record_id = p_record and s.id::text = v_id and s.id <> all(used);
      if not found then errs := errs || (name || ': không thuộc phiếu này. Hãy tải lại trang.'); continue; end if;
      used := used || l.id;
    end if;
    if num_nonnulls(strip(w.v ->> 'pd'), strip(w.v ->> 'ml'), strip(w.v ->> 'qty'), strip(w.v ->> 'exp')) = 0 then
      if l.id is not null then errs := errs || (name || ': không còn thông tin nào. Hãy bấm Xóa nếu muốn bỏ dòng này.'); end if;
      continue;
    end if;
    select * into d from parse_day(w.v ->> 'pd');
    if d.error is not null then errs := errs || format('%s, ngày sản xuất: %s.', name, d.error); else l.production_date := d.d; end if;
    select * into d from parse_day(w.v ->> 'exp');
    if d.error is not null then errs := errs || format('%s, hạn sử dụng: %s.', name, d.error); else l.expiry_date := d.d; end if;
    l.auto_lot := to_char(l.production_date, 'DDMMYY');
    if strip(w.v ->> 'auto') <> l.auto_lot then errs := errs || format('%s: số lô tự động của ngày %s là %s, không sửa tay được.', name, dmy(l.production_date), l.auto_lot); end if;
    if l.expiry_date < l.production_date then errs := errs || (name || ': hạn sử dụng trước ngày sản xuất.'); end if;
    l.manufacturer_lot := squash(w.v ->> 'ml');
    if length(l.manufacturer_lot) > 100 then errs := errs || (name || ': số lô nhà sản xuất tối đa 100 ký tự.'); end if;
    q := strip(w.v ->> 'qty');
    if q is not null and (q !~ '^[0-9]{1,14}([.,][0-9]{1,4})?$' or replace(q, ',', '.')::numeric <= 0) then
      errs := errs || (name || ': số lượng phải là số lớn hơn 0 (tối đa 4 chữ số thập phân), không dùng dấu phân cách hàng nghìn.');
    elsif q ~ '^[0-9]{1,3}(\.[0-9]{3})+$' and num(l.lot_qty) is distinct from q then   -- 2.000: nguoi doc hieu hai nghin, may hieu 2. Khong doan
      errs := errs || format('%s: số lượng “%s” có thể hiểu theo hai cách. Hãy nhập %s nếu là số nguyên, hoặc dùng dấu phẩy cho phần thập phân (%s).', name, q, replace(q, '.', ''), regexp_replace(q, '\.', ','));
    else l.lot_qty := replace(q, ',', '.')::numeric; end if;
    q := strip(w.v ->> 'uom'); u := null;
    if q is not null then select * into u from master_item m where m.id::text = q and m.type_prefix = 'UOM'; end if;
    if q is not null and (u.id is null or u.status <> 'ACTIVE' and u.id is distinct from l.qty_uom_id) then errs := errs || (name || ': đơn vị không có trong Master Data hoặc không còn được sử dụng.');
    else l.qty_uom_id := case when strip(w.v ->> 'qty') is not null then u.id end; end if;   -- don vi khong kem so luong thi khong noi len dieu gi
    wanted := wanted || jsonb_build_object('n', w.n, 'row', to_jsonb(l));
  end loop;
  select string_agg(lot_words(s), '; ' order by s.line_no) into lost from iqc_record_lot s where s.record_id = p_record and s.id <> all(used) and s.id <> all(gone);
  if lost is not null then errs := errs || format('Thiếu dòng lô đã lưu: %s. Hãy tải lại trang; thông tin lô không bị bỏ âm thầm.', lost); end if;
  gone := array(select g from unnest(gone) g where g <> all(used));
  if jsonb_array_length(wanted) > 200 then errs := errs || 'Tối đa 200 dòng lô trong một phiếu.'::text; end if;
end $$;

-- Cau hoi truoc khi doi lo ma ket qua da nhap dang dai dien.
create function qaf.lot_effects(p_record bigint, p_wanted jsonb, p_gone bigint[]) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  with want as (select (e.v ->> 'n')::integer as n, jsonb_populate_record(null::iqc_record_lot, e.v -> 'row') as l from jsonb_array_elements(p_wanted) e(v)),
  msg as (
    select 1 as part, w.n, case when o.id is null then format('Thêm dòng lô %s.', lot_words(w.l)) else format('Đổi dòng lô %s thành %s.', lot_words(o), lot_words(w.l)) end as text
      from want w left join iqc_record_lot o on o.id = (w.l).id and o.record_id = p_record
     where o.id is null or (o.production_date, o.manufacturer_lot) is distinct from ((w.l).production_date, (w.l).manufacturer_lot)
    union all select 2, o.line_no, format('Bỏ dòng lô %s.', lot_words(o)) from iqc_record_lot o where o.record_id = p_record and o.id = any(p_gone))
  select case when exists (select 1 from msg) and exists (select 1 from iqc_record_lot where record_id = p_record)
              then array['Phiếu đã có kết quả kiểm tra. Thay đổi lô làm đổi phạm vi mà các kết quả này đại diện:'] || (select array_agg(text order by part, n) from msg) else '{}' end $$;

-- -> {so dong tren trang: ma dong}. Dong khong doi thi khong ghi.
create function qaf.store_lots(p_record bigint, p_wanted jsonb, p_gone bigint[]) returns jsonb language plpgsql set search_path to qaf, pg_temp as $$
declare w record; l iqc_record_lot; v_next integer; ids jsonb := '{}';
begin
  select coalesce(max(line_no), 0) into v_next from iqc_record_lot where record_id = p_record;             -- ke ca dong sap bo: so dong khong dung lai
  delete from iqc_record_lot where record_id = p_record and id = any(p_gone);
  for w in select e.v ->> 'n' as n, e.v -> 'row' as j from jsonb_array_elements(p_wanted) with ordinality e(v, pos) order by e.pos loop
    l := jsonb_populate_record(null::iqc_record_lot, w.j);
    if l.id is null then
      v_next := v_next + 1;
      insert into iqc_record_lot (record_id, line_no, production_date, auto_lot, manufacturer_lot, lot_qty, expiry_date, qty_uom_id)
      values (p_record, v_next, l.production_date, l.auto_lot, l.manufacturer_lot, l.lot_qty, l.expiry_date, l.qty_uom_id) returning id into l.id;
    else
      update iqc_record_lot o set production_date = l.production_date, auto_lot = l.auto_lot, manufacturer_lot = l.manufacturer_lot, lot_qty = l.lot_qty, expiry_date = l.expiry_date, qty_uom_id = l.qty_uom_id
       where o.id = l.id and (o.production_date, o.auto_lot, o.manufacturer_lot, o.lot_qty, o.expiry_date, o.qty_uom_id) is distinct from (l.production_date, l.auto_lot, l.manufacturer_lot, l.lot_qty, l.expiry_date, l.qty_uom_id);
    end if;
    ids := ids || jsonb_build_object(w.n, l.id);
  end loop;
  return ids;
end $$;

-- Dau phieu cua phieu co dong lo: ngay san xuat chung, cac so lo cua nha san xuat, tong so luong khi moi dong da du (UP03, QD228).
create function qaf.summarize_lots(r qaf.iqc_record) returns qaf.iqc_record language plpgsql stable set search_path to qaf, pg_temp as $$
begin
  select case when count(distinct coalesce(production_date, 'infinity')) = 1 then min(production_date) end into r.production_date from iqc_record_lot where record_id = r.id;
  select string_agg(x.ml, '; ' order by x.first) into r.lot_no from (select manufacturer_lot ml, min(line_no) as first from iqc_record_lot where record_id = r.id and manufacturer_lot is not null group by 1) x;
  if lots_complete(r.id) then select sum(lot_qty), min(qty_uom_id) into r.received_qty, r.qty_uom_id from iqc_record_lot where record_id = r.id; end if;
  return r;
end $$;

create function qaf.asks_manufacturer(f qaf.form_version) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select exists (select 1 from form_items(f) i where i.kind = 'field' and i.key = 'manufacturer_org') $$;

-- Vi sao cac lo cua phieu nay khong kiem tra chung duoc (QD229).
create function qaf.lots_mixed(r qaf.iqc_record, f qaf.form_version) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare p text[] := '{}'; units text[]; size text[];
begin
  if r.lot_schema is null or (select count(*) < 2 from iqc_record_lot where record_id = r.id) then return p; end if;
  units := array(select m.name from master_item m where m.id in (select qty_uom_id from iqc_record_lot where record_id = r.id) order by m.name collate "C");
  if cardinality(units) > 1 then p := p || format('Các dòng lô dùng đơn vị khác nhau (%s) nên không cộng được và không lấy mẫu chung. Hãy dùng một đơn vị hoặc lập phiếu riêng.', array_to_string(units, ', ')); end if;
  if r.manufacturer_org_id is null and asks_manufacturer(f) then p := p || 'Phiếu nhiều lô cần khai báo Nhà sản xuất để xác nhận các lô cùng một nhà sản xuất.'::text; end if;
  if r.std_state = 'OK' then
    size := array(select m.name from iqc_sampling_applied a join standard_line l on l.version_id = r.standard_set_version_id and l.indicator_id = a.indicator_id join sampling_standard_version v on v.id = l.sampling_standard_version_id
                    join master_item m on m.id = a.indicator_id left join iqc_indicator_result i on i.record_id = r.id and i.indicator_id = a.indicator_id
                   where a.record_id = r.id and l.sampling_method = 'SM02' and v.structure <> 'CODE_LETTER' order by i.display_order, a.indicator_id);
    if cardinality(size) > 0 then
      p := p || format('Tiêu chuẩn %s tra cỡ mẫu theo số lượng của một lô (%s chỉ tiêu: %s%s). Nhiều lô không được suy mã chữ AQL từ tổng số lượng. Cần tiêu chuẩn đã phát hành khai báo trực tiếp mã chữ, hoặc lập phiếu riêng cho từng lô.',
        version_label(r.standard_set_version_id), cardinality(size), array_to_string(size[1:3], '; '), case when cardinality(size) > 3 then ' …' else '' end);
    end if;
  end if;
  return p;
end $$;

-- Yeu cau da luu roi ma cau tra loi bi mat tren duong: tra lai cung ma dong.
create function qaf.replay_lots(p_record bigint, p jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  with w as (select (e.v ->> 'n')::integer as n, strip(e.v ->> 'id') as id, num_nonnulls(strip(e.v ->> 'pd'), strip(e.v ->> 'ml'), strip(e.v ->> 'qty'), strip(e.v ->> 'exp')) > 0 as filled from jsonb_array_elements(coalesce(p -> 'rows', '[]')) e(v)),
  fresh as (select s.id, row_number() over (order by s.line_no) as k from iqc_record_lot s where s.record_id = p_record and s.id::text not in (select w.id from w where w.id is not null)),
  empty as (select w.n, row_number() over (order by w.n) as k from w where w.id is null and w.filled)
  select coalesce(jsonb_object_agg(x.n, x.id), '{}') from (select w.n, w.id::bigint as id from w where w.id is not null union all select e.n, f.id from empty e join fresh f using (k)) x $$;

-- ---------------------------------------------------------------- Ket luan (UP04, QD242)
-- Nguoi nhap chon; he thong chi danh gia. Trong luc nhap, lua chon nam trong draft va mang dau van tay cua du lieu luc chon.
create function qaf.overall(p_record bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  with x as (select result from iqc_indicator_result where record_id = p_record), y as (select result from x union all select result from iqc_condition_result where record_id = p_record)
  select case when (select std_state from iqc_record where id = p_record) <> 'OK' or not exists (select 1 from x) or exists (select 1 from y where result in ('INCOMPLETE', 'NO_STANDARD')) then 'INCOMPLETE'
              when exists (select 1 from y where result = 'FAIL') then 'FAIL' else 'PASS' end $$;
create function qaf.overall_name(s text) returns text language sql immutable set search_path to '' as $$ select case s when 'PASS' then 'Đạt' when 'FAIL' then 'Không đạt' else 'Chưa đủ dữ liệu' end $$;
create function qaf.allowed(p_overall text) returns text[] language sql immutable set search_path to '' as $$
  select case p_overall when 'PASS' then array['ACCEPT', 'CONDITIONAL', 'PARTIAL', 'REJECT'] when 'FAIL' then array['CONDITIONAL', 'PARTIAL', 'REJECT'] else '{}' end $$;

create function qaf.lot_facts(p_record bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_object_agg(l.line_no, jsonb_build_object('production_date', l.production_date, 'auto_lot', l.auto_lot, 'manufacturer_lot', l.manufacturer_lot, 'qty', num(l.lot_qty), 'uom', m.master_code, 'expiry_date', l.expiry_date)), '{}')
    from iqc_record_lot l left join master_item m on m.id = l.qty_uom_id where l.record_id = p_record $$;

-- Dau van tay cua moi thu ma danh gia va so luong trong ket luan dua vao.
create function qaf.basis(p_record bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select sha(jsonb_build_array(r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.standard_set_version_id, r.std_state, num(r.received_qty), r.qty_uom_id,
    (select jsonb_object_agg(c.condition_code, c.result) from iqc_condition_result c where c.record_id = r.id), case when r.lot_schema is not null then lot_facts(r.id) end,
    (select jsonb_agg(jsonb_build_array(i.indicator_id, i.result, i.defect_count, a.sample_n, a.ac, a.re,
              (select jsonb_agg(jsonb_build_array(s.sample_no, s.state, num(s.value_num), s.value_pf, s.judge) order by s.sample_no) from iqc_sample_result s where s.indicator_result_id = i.id)) order by i.indicator_id)
       from iqc_indicator_result i left join iqc_sampling_applied a on a.record_id = i.record_id and a.indicator_id = i.indicator_id where i.record_id = r.id)))
  from iqc_record r where r.id = p_record $$;

create function qaf.clean_text(v text) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select left(coalesce(string_agg(squash(x.line), E'\n' order by x.n) filter (where squash(x.line) is not null), ''), 2000) from regexp_split_to_table(coalesce(v, ''), '\r\n|[\n\r\u000b\u000c\u0085\u2028\u2029]') with ordinality x(line, n) $$;

-- p: {final, reason, acceptance_conditions, accepted_qty, partial_scope, use_conditions, basis}; o khong gui thi giu.
create function qaf.take_conclusion(p_user integer, p_old jsonb, p jsonb) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare k text; n jsonb := '{}'; filled boolean := false;
begin
  if not (p ?| array['final', 'reason', 'acceptance_conditions', 'accepted_qty', 'partial_scope', 'use_conditions', 'basis']) then return p_old; end if;
  foreach k in array array['final', 'reason', 'acceptance_conditions', 'accepted_qty', 'partial_scope', 'use_conditions', 'basis'] loop
    n := n || jsonb_build_object(k, case when p ? k then clean_text(p ->> k) else coalesce(p_old ->> k, '') end);
  end loop;
  if conclusion_name(n ->> 'final') is null then n := n || '{"final": "", "basis": ""}'; end if;
  if n ->> 'final' <> '' then
    if n ->> 'final' = coalesce(p_old ->> 'final', '') and n ->> 'basis' = coalesce(p_old ->> 'basis', '') then n := n || jsonb_build_object('by', p_old -> 'by', 'at', p_old -> 'at');
    else n := n || jsonb_build_object('by', p_user, 'at', now()); end if;
  end if;
  select bool_or(n ->> x <> '') into filled from unnest(array['final', 'reason', 'acceptance_conditions', 'accepted_qty', 'partial_scope', 'use_conditions']) x;
  return case when filled then n end;
end $$;

-- ---------------------------------------------------------------- Anh chup va nhat ky
-- Moi noi dung cua mot Revision, dang phang {khoa: gia tri}. Danh muc lay ten luc nop, nen doi ten sau nay khong lam doi noi dung.
create function qaf.snapshot(p_record bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('record', record_label(r.record_code, r.revision_no), 'status', r.status, 'form_version', g.form_code || ' ' || f.version_label, 'standard', version_label(r.standard_set_version_id), 'std_state', r.std_state, 'rule_version', r.rule_version)
    || (select jsonb_object_agg('fields.' || x.key, case x.kind when 'FK' then (select to_jsonb(case when (s.m ->> 'id')::bigint = i.id then concat(s.m ->> 'code', ' ', s.m ->> 'name') else concat(i.master_code, ' ', i.name) end)
               from master_item i left join lateral (select r.extra -> 'snapshot' -> 'master' -> x.key) s(m) on true where i.id = (j.v ->> (x.key || '_id'))::bigint)
             when 'QTY' then to_jsonb(num(r.received_qty)) else j.v -> x.key end) from core_fields() x)
    || coalesce((select jsonb_object_agg('conditions.' || c.condition_code, c.result) from iqc_condition_result c where c.record_id = r.id), '{}')
    || coalesce((select jsonb_object_agg('indicators.' || m.master_code || '.' || y.k, y.v) from iqc_indicator_result i join master_item m on m.id = i.indicator_id
                   left join iqc_sampling_applied a on a.record_id = i.record_id and a.indicator_id = i.indicator_id left join master_item u on u.id = a.sample_uom_id
                   cross join lateral (values ('result', to_jsonb(i.result)), ('d', to_jsonb(i.defect_count)),
                     ('plan', case when a.record_id is not null then jsonb_build_array(a.code_letter, a.sample_n, num(a.aql), a.ac, a.re, a.basis) || case when a.accept_rule is not null then jsonb_build_array(a.chosen_letter, a.accept_rule) else '[]' end
                              || case when a.unit_state is not null then jsonb_build_array(a.unit_state, u.master_code, num(a.available_qty)) else '[]' end end),
                     ('samples', (select coalesce(jsonb_agg(case when s.state <> 'ENTERED' then s.state else coalesce(num(s.value_num), s.value_pf) end order by s.sample_no), '[]') from iqc_sample_result s where s.indicator_result_id = i.id))) y(k, v)
                  where i.record_id = r.id), '{}')
    || case when r.lot_schema is not null then coalesce((select jsonb_object_agg('lots.' || l.key || '.' || y.key, y.value) from jsonb_each(lot_facts(r.id)) l cross join lateral jsonb_each(l.value) y), '{}') else '{}' end
    || coalesce((select jsonb_object_agg('extra.' || y.key, y.value) from jsonb_each_text(record_values(r.extra)) y), '{}')
    || (select jsonb_build_object('conclusion.suggested', c.suggested, 'conclusion.final', c.final, 'conclusion.reason', c.reason, 'conclusion.acceptance_conditions', c.acceptance_conditions, 'conclusion.lot_total_qty', num(c.lot_total_qty),
              'conclusion.accepted_qty', num(c.accepted_qty), 'conclusion.rejected_qty', num(c.rejected_qty), 'conclusion.partial_scope', c.partial_scope, 'conclusion.use_conditions', c.use_conditions)
            || case when c.chosen_by is not null then jsonb_build_object('conclusion.chosen_by', c.chosen_by::text, 'conclusion.basis', c.basis_sha256) else '{}' end
            || case when c.draft is not null then (select jsonb_object_agg('conclusion_draft.' || y, nullif(c.draft ->> y, '')) from unnest(array['final', 'reason', 'acceptance_conditions', 'accepted_qty', 'partial_scope', 'use_conditions']) y)
                 || jsonb_build_object('conclusion_draft.confirmed_for', nullif(left(c.draft ->> 'basis', 12), '')) else '{}' end from iqc_conclusion c where c.record_id = r.id)
  from iqc_record r join form_version f on f.id = r.form_version_id join form g on g.id = f.form_id cross join lateral to_jsonb(r) j(v) where r.id = p_record $$;

-- {khoa: [cu, moi]} cua nhung gi da doi. Danh sach mau tach theo tung mau.
create function qaf.diff(a jsonb, b jsonb) returns jsonb language sql immutable set search_path to '' as $$
  with k as (select jsonb_object_keys(a || b) as key), d as (select key, coalesce(a -> key, 'null') as x, coalesce(b -> key, 'null') as y from k where coalesce(a -> key, 'null') <> coalesce(b -> key, 'null')),
  cell as (select d.key || '.' || g.n as key, coalesce(case when jsonb_typeof(d.x) = 'array' then d.x -> (g.n - 1) end, 'null') as x, coalesce(case when jsonb_typeof(d.y) = 'array' then d.y -> (g.n - 1) end, 'null') as y
             from d cross join lateral generate_series(1, greatest(case when jsonb_typeof(d.x) = 'array' then jsonb_array_length(d.x) else 0 end, case when jsonb_typeof(d.y) = 'array' then jsonb_array_length(d.y) else 0 end)) g(n) where d.key like '%.samples'
            union all select * from d where d.key not like '%.samples')
  select coalesce(jsonb_object_agg(key, jsonb_build_array(x, y)), '{}') from cell where x <> y $$;

-- Cac mau lien nhau ve mot khoa: "….samples.1-32": ["EMPTY", ["12.1", "12.3"]]. Gia tri bang nhau chi ghi mot lan. -> {b: truoc, a: sau}
create function qaf.ranges(p jsonb, out b jsonb, out a jsonb) language sql immutable set search_path to '' as $$
  with e as (select x.key, x.value, regexp_match(x.key, '^(.*\.samples)\.([0-9]+)$') as m from jsonb_each(p) x),
  s as (select m[1] as key, m[2]::integer as n, value, m[2]::integer - row_number() over (partition by m[1] order by m[2]::integer) as run from e where m is not null),
  g as (select key || '.' || min(n) || case when count(*) > 1 then '-' || max(n) else '' end as key,
               case when count(distinct value -> 0) = 1 then min((value -> 0)::text)::jsonb else jsonb_agg(value -> 0 order by n) end as x,
               case when count(distinct value -> 1) = 1 then min((value -> 1)::text)::jsonb else jsonb_agg(value -> 1 order by n) end as y from s group by key, run
        union all select key, value -> 0, value -> 1 from e where m is null)
  select coalesce(jsonb_object_agg(key, x), '{}'), coalesce(jsonb_object_agg(key, y), '{}') from g $$;

-- Ket thuc dot go: gop cac dong nho thanh mot su kien AUTOSAVE cho moi nhom, roi moi xoa dong nho. Mot nhom: cung nguoi, phien, trang thai, khong nghi qua 30 phut.
create function qaf.close_draft(p_record bigint) returns integer language plpgsql set search_path to qaf, pg_temp as $$
declare g record; n integer := 0; v_label text;
begin
  select record_label(record_code, revision_no) into v_label from iqc_record where id = p_record;
  for g in
    with d as (select c.*, case when (c.user_id, c.session, c.status) is distinct from (lag(c.user_id) over w, lag(c.session) over w, lag(c.status) over w) or c.at - lag(c.at) over w > interval '30 minutes' then 1 else 0 end as cut
                 from iqc_draft_change c where c.record_id = p_record window w as (order by c.id)),
    t as (select d.*, sum(cut) over (order by id) as grp from d),
    v as (select t.grp, x.key, jsonb_build_array((array_agg(x.value -> 0 order by t.id))[1], (array_agg(x.value -> 1 order by t.id desc))[1]) as pair from t cross join lateral jsonb_each(t.changes) x group by t.grp, x.key)
    select t.grp, min(t.id) as first_id, max(t.id) as last_id, min(t.at) as first_at, max(t.at) as last_at, count(*) as saves, min(t.user_id) as user_id, min(t.session) as session, min(t.status) as status,
           (select jsonb_object_agg(v.key, v.pair) from v where v.grp = t.grp) as flat from t group by t.grp order by t.grp
  loop
    insert into audit_log (at, username, action, entity, entity_id, before, after)
    select g.last_at, u.username, 'AUTOSAVE', 'iqc_record', v_label, x.b, x.a || jsonb_build_object('_draft', jsonb_build_object('from', g.first_at, 'to', g.last_at, 'saves', g.saves, 'status', g.status, 'session', g.session,
             'record', p_record, 'rows', jsonb_build_array(g.first_id, g.last_id), 'merged_at', clock_timestamp())) from auth_user u, ranges(coalesce(g.flat, '{}')) x where u.id = g.user_id;
    n := n + 1;
  end loop;
  if n > 0 then delete from iqc_draft_change where record_id = p_record; end if;
  return n;
end $$;

-- Tu luu chi them mot dong nho. Thay mot gia tri da co o truong quyet dinh viec kiem tra, hoac dieu nguoi dung da xac nhan, thi ghi ngay thanh su kien rieng.
create function qaf.log_save(p_record bigint, p_user integer, p_changed jsonb, p_auto boolean, p_session text, p_asked boolean) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare x record;
begin
  if p_auto and not p_asked and not exists (select 1 from jsonb_each(p_changed) c where c.key ~ '^(fields\.(factory|package|supplier_org|manufacturer_org|qty_uom|received_qty|received_date|inspection_date)|lots\.|form_version|rule_version|standard|status|conclusion_draft\.(final|confirmed_for))'
        and c.value -> 0 not in ('null', '""', '"MISSING"')) then
    insert into iqc_draft_change (record_id, user_id, session, status, changes, at) select p_record, p_user, coalesce(nullif(left(p_session, 16), ''), '-'), r.status, p_changed, clock_timestamp() from iqc_record r where r.id = p_record;
    return;
  end if;
  perform close_draft(p_record);
  select * into x from ranges(p_changed);
  perform audit(p_user, case when p_auto then 'AUTOSAVE' else 'UPDATE' end, 'iqc_record', (select record_label(record_code, revision_no) from iqc_record where id = p_record), x.b, x.a);
end $$;

-- ---------------------------------------------------------------- Ai duoc sua
create function qaf.can_edit(p_user integer, r qaf.iqc_record) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select editable(r.status) and may(p_user, 'iqc.change_iqcrecord', r.factory_id) and (r.revision_no > 1 or r.created_by = p_user) $$;

-- Khoa dong phieu roi moi doc. Phieu cua giai doan truoc chi de tra cuu.
create function qaf.lock_record(p_record bigint) returns qaf.iqc_record language plpgsql set search_path to qaf, pg_temp as $$
declare r iqc_record;
begin
  if exists (select 1 from db_setting where mode = 'READ_ONLY') then perform refuse('Database này đang ở chế độ chỉ đọc nên chưa lưu được. Dữ liệu đã lưu không bị mất.', 'DB_READ_ONLY'); end if;
  select * into r from iqc_record where id = p_record for update;
  if r.id is null then perform refuse('Không tìm thấy phiếu này.', 'NOT_FOUND'); end if;
  if r.data_use <> (select case stage when 'TEST' then 'TEST' when 'UAT' then 'UAT' else 'OFFICIAL' end from qaf_environment) then
    perform refuse('Phiếu UAT được giữ để tra cứu, không thao tác được sau khi vận hành chính thức.', 'NOT_ALLOWED');
  end if;
  return r;
end $$;

create function qaf.has_results(p_record bigint) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select exists (select 1 from iqc_sample_result s join iqc_indicator_result i on i.id = s.indicator_result_id where i.record_id = p_record and s.state <> 'EMPTY')
      or exists (select 1 from iqc_condition_result where record_id = p_record and result <> 'INCOMPLETE') $$;

-- Doi doi tuong, nha cung cap, nha san xuat, nha may hoac ngay kiem tra thi ket qua da nhap se ra sao. Rong: khong co gi phai hoi.
create function qaf.change_effects(r qaf.iqc_record, o qaf.iqc_record, f qaf.form_version, p_unlinked text[], p_refresh boolean, out msgs text[], out entered boolean) language plpgsql stable set search_path to qaf, pg_temp as $$
declare names jsonb := form_labels(f); s record; x record; old_name text; new_name text; out_ text; kind_ text;
begin
  msgs := array(select format('%s %s — %s chưa liên kết với đối tượng mới nên sẽ để trống.', names ->> u.k, m.master_code, m.name) from unnest(p_unlinked) with ordinality u(k, n)
                  join master_item m on m.id = case u.k when 'supplier_org' then o.supplier_org_id else o.manufacturer_org_id end order by u.n);
  entered := has_results(o.id);
  if not entered then return; end if;
  if r.package_id <> o.package_id then
    select (select count(*) from iqc_sample_result s1 join iqc_indicator_result i on i.id = s1.indicator_result_id where i.record_id = o.id and s1.state <> 'EMPTY') as cells,
           (select count(*) from iqc_condition_result c where c.record_id = o.id and c.result <> 'INCOMPLETE') as conds into x;
    select name into old_name from master_item where id = o.package_id; select name into new_name from master_item where id = r.package_id;
    msgs := msgs || format('Đối tượng đổi từ %s sang %s: %s mẫu và %s điều kiện đã nhập thuộc đối tượng cũ.', old_name, new_name, x.cells, x.conds);
  end if;
  -- cung cach chon nhu rebuild(): chon mot lan va giu, tru khi thong tin quyet dinh doi, tieu chuan bi thu hoi hoac nguoi nhap yeu cau
  if not p_refresh and o.std_state = 'OK' and o.standard_set_version_id is not null and (r.revision_no > 1 or exists (select 1 from standard_set_version v where v.id = o.standard_set_version_id and v.status = 'APPROVED')
       and (o.package_id, o.supplier_org_id, o.manufacturer_org_id, o.factory_id, o.inspection_date) is not distinct from (r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date)) then return; end if;
  select * into s from resolve_standard(coalesce(nullif(f.layout ->> 'standard_group', ''), 'STD02'), r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date);
  if s.version_id is not distinct from o.standard_set_version_id then return; end if;
  msgs := msgs || format('Tiêu chuẩn đổi từ %s sang %s.', coalesce(version_label(o.standard_set_version_id), 'chưa có'), case s.state when 'OK' then version_label(s.version_id) when 'MISSING' then 'chưa có tiêu chuẩn phù hợp' else 'nhiều tiêu chuẩn cùng khớp' end);
  if s.version_id is null then
    msgs := msgs || 'Kết quả đã nhập được giữ lại nhưng không được đánh giá cho đến khi có tiêu chuẩn.'::text;
    return;
  end if;
  select string_agg(m.name, '; ' order by i.display_order, i.id) filter (where l.id is null and f.layout ->> 'indicator_source' = 'STANDARD'),
         string_agg(m.name, '; ' order by i.display_order, i.id) filter (where exists (select 1 from iqc_sample_result z where z.indicator_result_id = i.id and z.state = 'ENTERED' and (z.value_num is null) <> (l.result_type = 'PASS_FAIL')))
    into out_, kind_ from iqc_indicator_result i join master_item m on m.id = i.indicator_id left join standard_line l on l.version_id = s.version_id and l.indicator_id = i.indicator_id
   where i.record_id = o.id and exists (select 1 from iqc_sample_result z where z.indicator_result_id = i.id and z.state <> 'EMPTY');
  if out_ is not null then msgs := msgs || format('Không có trong tiêu chuẩn mới, kết quả sẽ bị bỏ khỏi phiếu (Nhật ký vẫn lưu): %s.', out_); end if;
  if kind_ is not null then msgs := msgs || format('Đổi cách ghi kết quả (số đo / đạt–không đạt), giá trị cũ không dùng được: %s.', kind_); end if;
end $$;

-- p {don vi lay mau hoac 0: so don vi co trong lo}
create function qaf.parse_units(p jsonb, out units jsonb, out errs text[]) language plpgsql immutable set search_path to qaf, pg_temp as $$
declare x record; t text;
begin
  units := '{}'; errs := '{}';
  for x in select * from jsonb_each_text(coalesce(p, '{}')) where key ~ '^[0-9]+$' loop
    t := strip(x.value);
    if t is not null and (t !~ '^[0-9]{1,12}([.,][0-9]{1,4})?$' or replace(t, ',', '.')::numeric <= 0) then errs := errs || 'Số đơn vị lấy mẫu có trong lô: chỉ nhận số lớn hơn 0.'::text;
    else units := units || jsonb_build_object(x.key, replace(t, ',', '.')::numeric); end if;
  end loop;
end $$;

-- Nhung gi rebuild() ghi ma anh chup khong neu het (so don vi trong lo, ghi chu danh gia, ket qua tung mau).
create function qaf.stored_rows(p_record bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select sha(jsonb_build_array((select jsonb_agg(to_jsonb(a) order by a.indicator_id) from iqc_sampling_applied a where a.record_id = p_record), (select jsonb_agg(to_jsonb(i) order by i.id) from iqc_indicator_result i where i.record_id = p_record),
    (select string_agg(s.indicator_result_id || ' ' || s.sample_no || ' ' || coalesce(s.judge, ''), ',' order by s.indicator_result_id, s.sample_no) from iqc_sample_result s join iqc_indicator_result i on i.id = s.indicator_result_id where i.record_id = p_record),
    (select jsonb_build_array(c.suggested, c.suggested_note) from iqc_conclusion c where c.record_id = p_record))) $$;

-- Dieu trang web can sau moi lan luu.
create function qaf.record_answer(p_record bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', r.id, 'record', record_label(r.record_code, r.revision_no), 'status', r.status, 'status_name', status_name(r.status), 'row_version', r.row_version, 'saved_at', r.last_saved_at, 'std_state', r.std_state, 'standard', version_label(r.standard_set_version_id),
    'received_qty', num(r.received_qty), 'qty_uom', r.qty_uom_id,
    'indicators', (select coalesce(jsonb_agg(jsonb_build_object('id', i.indicator_id, 'result', i.result, 'defects', i.defect_count, 'note', i.eval_note, 'n', a.sample_n, 'ac', a.ac, 're', a.re,
        'judge', (select string_agg(case s.judge when 'PASS' then 'P' when 'FAIL' then 'F' else '-' end, '' order by s.sample_no) from iqc_sample_result s where s.indicator_result_id = i.id)) order by i.display_order, i.id), '[]')
        from iqc_indicator_result i left join iqc_sampling_applied a on a.record_id = i.record_id and a.indicator_id = i.indicator_id where i.record_id = r.id),
    'conclusion', (select jsonb_build_object('overall', v.o, 'overall_name', overall_name(v.o), 'allowed', allowed(v.o), 'note', c.suggested_note, 'suggested', c.suggested, 'now', v.b, 'final', coalesce(c.draft ->> 'final', c.final),
        'stale', coalesce(c.draft ->> 'final', '') <> '' and c.draft ->> 'basis' <> v.b, 'wrong', coalesce(c.draft ->> 'final', '') <> '' and v.o <> 'INCOMPLETE' and c.draft ->> 'final' <> all(allowed(v.o)))
        from iqc_conclusion c cross join (select overall(r.id) as o, basis(r.id) as b) v where c.record_id = r.id))
  from iqc_record r where r.id = p_record $$;

-- ---------------------------------------------------------------- Tao phieu
create function qaf.pick_form(p_code text) returns qaf.form_version language plpgsql stable set search_path to qaf, pg_temp as $$
declare n integer; f form_version;
begin
  select count(*) into n from form g join form_version v on v.form_id = g.id and v.status = 'EFFECTIVE' where g.module_code = 'M02' and (p_code is null or g.form_code = p_code);
  if n = 1 then
    select v.* into f from form g join form_version v on v.form_id = g.id and v.status = 'EFFECTIVE' where g.module_code = 'M02' and (p_code is null or g.form_code = p_code);
    return f;
  end if;
  if p_code is not null then perform refuse(format('Biểu mẫu ''%s'' không tồn tại, không thuộc module IQC hoặc chưa có phiên bản đang hiệu lực.', p_code)); end if;
  if n > 1 then perform refuse('Có nhiều biểu mẫu IQC đang hiệu lực. Hãy chọn biểu mẫu cho phiếu mới.'); end if;
  perform refuse('Chưa có biểu mẫu IQC nào có phiên bản đang hiệu lực. Hãy phát hành phiên bản trong mục Biểu mẫu.');
end $$;

-- p {factory, package, form, request}. request: ma cua lan bam; bam hai lan chi tao mot phieu.
create function public.qaf_record_create(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  u integer := need('iqc.add_iqcrecord'); v_request uuid := (p ->> 'request')::uuid; r iqc_record; f form_version; fac master_item; obj master_item; h record; raw jsonb; vals jsonb; n integer; s db_setting;
begin
  if v_request is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_request::text, 0));
    select * into r from iqc_record x where x.created_by = u and x.client_request_id = v_request;
    if r.id is not null then return record_answer(r.id) || jsonb_build_object('created', false); end if;
  end if;
  select * into s from db_setting;
  if s.mode <> 'OPEN' or used_mb() * 100 / s.limit_mb >= 85 then perform refuse('Database này đang ngừng nhận phiếu mới.', 'NO_NEW_RECORDS'); end if;
  f := pick_form(strip(p ->> 'form'));
  select * into fac from master_item m where m.id::text = p ->> 'factory' and m.type_prefix = 'FAC' and m.status = 'ACTIVE';
  select * into obj from master_item m where m.id::text = p ->> 'package' and m.type_prefix = object_type(f) and m.status = 'ACTIVE';
  if fac.id is null or obj.id is null then
    perform refuse(format('Hãy chọn nhà máy và %s đang sử dụng (biểu mẫu %s dùng cho %s).', object_word(object_type(f)), (select form_code from form where id = f.form_id), object_word(object_type(f))));
  end if;
  if not may(u, 'iqc.add_iqcrecord', fac.id) then perform refuse(format('Bạn chưa được giao quyền nhập liệu tại nhà máy %s nên không tạo được phiếu.', fac.name), 'NOT_ALLOWED'); end if;
  begin
    n := qaf_next_record_no(today());
  exception when raise_exception then
    if sqlerrm = 'NO_CODE_LEFT' then perform refuse('Đã cấp hết mã phiếu trong ngày của Database này.', 'NO_NEW_RECORDS'); end if;
    raise;
  end;
  insert into iqc_record (record_code, form_version_id, factory_id, package_id, received_date, inspection_date, status, client_request_id, created_by, updated_by, lot_schema)
  values (format('IQC-%s-%s', to_char(today(), 'YYYYMMDD'), lpad(n::text, 6, '0')), f.id, fac.id, obj.id, today(), today(), 'DRAFT', v_request, u, u, 'lots.v1') returning * into r;
  -- Gia tri mac dinh cua bieu mau; gia tri khong con hop le thi de trong cho nguoi nhap.
  select coalesce(jsonb_object_agg(i.key, case when c.kind = 'FK' and i.key not in ('factory', 'package') then coalesce((select m.id::text from master_item m where m.master_code = i.dflt and m.status = 'ACTIVE'), '') else i.dflt end), '{}')
    into raw from form_items(f) i join core_fields() c on c.key = i.key where i.kind = 'field' and i.dflt is not null;
  select coalesce(jsonb_object_agg(b.key, b.dflt), '{}') into vals from business_fields(f) b where b.dflt is not null;
  if raw <> '{}' or vals <> '{}' then
    select * into h from parse_header(r, f, raw, false);
    r := h.r;
    update iqc_record x set received_date = coalesce(r.received_date, x.received_date), received_time = r.received_time, inspection_date = r.inspection_date, coa_issue_date = r.coa_issue_date, coa_no = r.coa_no, container_no = r.container_no, lid_lot_no = r.lid_lot_no,
      note = r.note, received_qty = r.received_qty, qty_uom_id = r.qty_uom_id, supplier_org_id = r.supplier_org_id, manufacturer_org_id = r.manufacturer_org_id, lid_manufacturer_org_id = r.lid_manufacturer_org_id, lid_supplier_org_id = r.lid_supplier_org_id,
      extra = with_values(null, vals) where x.id = r.id;
  end if;
  insert into record_status_history (record_id, from_status, to_status, by_user, at) values (r.id, null, 'DRAFT', u, clock_timestamp());
  perform rebuild(r.id);
  perform audit(u, 'CREATE', 'iqc_record', record_label(r.record_code, 1), null, jsonb_build_object('status', 'DRAFT', 'package', obj.master_code, 'factory', fac.master_code));
  return record_answer(r.id) || jsonb_build_object('created', true);
end $$;

-- ---------------------------------------------------------------- Luu phieu
-- p: chi can gui o da doi.
--   row_version: ban dang mo; save_id: ma cua lan gui (gui lai cung ma thi chi ghi mot lan); auto: tu luu; session: phien go
--   fields {truong loi: chu}, extra {truong nghiep vu: chu}, samples {chi tieu: {so mau: chu}}, conds {ma: PASS|FAIL|NA}, units {don vi hoac 0: so}, lots {rows, del}, conclusion {final, ...}
--   confirm: keep | clear, confirm_lots: true (tra loi cau hoi NEED_CONFIRM); refresh: chon lai tieu chuan
create function public.qaf_record_save(p_id bigint, p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  u integer := uid(); r iqc_record; o iqc_record; f form_version; h record; x record; l record; e record; un record; k text; errs text[]; asked text[] := '{}'; v_note text;
  v_save uuid := (p ->> 'save_id')::uuid; v_confirm text := p ->> 'confirm'; v_refresh boolean := coalesce((p ->> 'refresh')::boolean, false); v_auto boolean := coalesce((p ->> 'auto')::boolean, false);
  samples jsonb := coalesce(p -> 'samples', '{}'); conds jsonb := coalesce(p -> 'conds', '{}'); before jsonb; after jsonb; v_draft jsonb; new_draft jsonb; ids jsonb := '{}'; changed jsonb; v_rows text;
begin
  r := lock_record(p_id); o := r;
  if not editable(r.status) then perform refuse(format('Hồ sơ đang ở trạng thái “%s” nên không sửa được.', status_name(r.status)), 'STALE'); end if;
  if not can_edit(u, r) then perform refuse(coalesce(nullif(why_not(u, r), ''), 'Bạn không có quyền sửa hồ sơ này.'), 'NOT_ALLOWED'); end if;
  if v_save = r.last_save_id and r.updated_by = u then return record_answer(p_id) || jsonb_build_object('changed', false, 'lots', replay_lots(p_id, p -> 'lots')); end if;
  if (p ->> 'row_version')::integer is distinct from r.row_version then perform refuse('Hồ sơ đã được thay đổi ở nơi khác sau khi bạn mở. Hãy tải lại trang (dữ liệu đã lưu không bị mất).', 'STALE'); end if;
  if v_refresh and r.revision_no > 1 then
    perform refuse('Phiếu mở lại giữ tiêu chuẩn của Revision trước. Việc đổi tiêu chuẩn phải làm ở chức năng “Đổi tiêu chuẩn” (người có quyền, có lý do và xem trước tác động).');
  end if;
  select * into f from form_version where id = r.form_version_id;
  before := snapshot(p_id); v_rows := stored_rows(p_id);
  select c.draft into v_draft from iqc_conclusion c where c.record_id = p_id;

  select * into h from parse_header(r, f, coalesce(p -> 'fields', '{}'), true);
  select * into un from parse_units(p -> 'units');
  errs := h.errs || un.errs;
  if p ? 'lots' and r.lot_schema is not null then select * into l from parse_lots(p_id, p -> 'lots'); errs := errs || l.errs; end if;
  select * into x from parse_extra(f, record_values(r.extra), coalesce(p -> 'extra', '{}'));
  perform refuse_all(errs || x.errs);
  r := h.r;
  if r.factory_id <> o.factory_id and not may(u, 'iqc.change_iqcrecord', r.factory_id) then
    perform refuse(format('Bạn chưa được giao quyền nhập liệu tại nhà máy %s.', (select name from master_item where id = r.factory_id)), 'NOT_ALLOWED');
  end if;
  r.extra := with_values(r.extra, x.vals);

  select * into e from change_effects(r, o, f, h.unlinked, v_refresh);
  if cardinality(e.msgs) > 0 then
    if v_confirm is null or v_confirm not in ('keep', 'clear') then perform ask(e.msgs, case when e.entered then array['keep', 'clear'] else array['keep'] end); end if;
    if v_confirm = 'clear' then
      delete from iqc_sample_result s using iqc_indicator_result i where i.id = s.indicator_result_id and i.record_id = p_id;
      update iqc_condition_result set result = 'INCOMPLETE' where record_id = p_id and result <> 'INCOMPLETE';
      samples := '{}'; conds := '{}';
    end if;
  end if;
  if 'supplier_org' = any(h.unlinked) then r.supplier_org_id := null; end if;   -- nguoi dung da dong y: hai don vi nay khong thuoc doi tuong moi
  if 'manufacturer_org' = any(h.unlinked) then r.manufacturer_org_id := null; end if;
  if p ? 'lots' and r.lot_schema is not null then
    if has_results(p_id) then asked := lot_effects(p_id, l.wanted, l.gone); end if;
    if cardinality(asked) > 0 and not coalesce((p ->> 'confirm_lots')::boolean, false) then perform ask(asked, array['lots']); end if;
    ids := store_lots(p_id, l.wanted, l.gone);
    r := summarize_lots(r);
  end if;
  if r is distinct from o then
    update iqc_record z set factory_id = r.factory_id, package_id = r.package_id, received_date = r.received_date, received_time = r.received_time, received_qty = r.received_qty, qty_uom_id = r.qty_uom_id, supplier_org_id = r.supplier_org_id,
      manufacturer_org_id = r.manufacturer_org_id, inspection_date = r.inspection_date, production_date = r.production_date, coa_no = r.coa_no, coa_issue_date = r.coa_issue_date, lot_no = r.lot_no, container_no = r.container_no,
      lid_manufacturer_org_id = r.lid_manufacturer_org_id, lid_supplier_org_id = r.lid_supplier_org_id, lid_lot_no = r.lid_lot_no, note = r.note, extra = r.extra where z.id = p_id;
  end if;
  perform rebuild(p_id, o, samples, conds, un.units, coalesce(v_confirm in ('keep', 'clear'), false), v_refresh);
  new_draft := take_conclusion(u, v_draft, coalesce(p -> 'conclusion', '{}'));
  if new_draft is distinct from v_draft then update iqc_conclusion set draft = new_draft where record_id = p_id; end if;
  after := snapshot(p_id);
  changed := diff(before, after);
  -- Gui lai dung nhung gi dang co: khong co gi de ghi.
  if changed <> '{}' or r is distinct from o or new_draft is distinct from v_draft or v_rows <> stored_rows(p_id) then
    update iqc_record z set row_version = z.row_version + 1, last_save_id = v_save, updated_by = u, updated_at = clock_timestamp(), last_saved_at = clock_timestamp() where z.id = p_id;
    if changed <> '{}' then perform log_save(p_id, u, changed, v_auto, p ->> 'session', cardinality(e.msgs) > 0 or cardinality(asked) > 0 or v_refresh); end if;
  end if;
  return record_answer(p_id) || jsonb_build_object('changed', changed <> '{}', 'lots', ids);
end $$;
