-- D3-06 phan 1: thu vien truong va cau truc danh muc tren Web. Cung quy tac va cau chu voi ban LOCAL.
-- Nhap -> gui kiem tra -> da kiem tra -> phat hanh. Nguoi soan khong tu kiem tra, khong tu phat hanh. Phien ban da phat hanh khong sua: muon doi thi tao phien ban moi.

-- ---------------------------------------------------------------- Ten goi dung chung cua ba phan: truong, cau truc, bieu mau
create function qaf.cfg_names() returns jsonb language sql immutable set search_path to '' as $$ select '{
  "type": [["text", "Văn bản"], ["longtext", "Văn bản dài"], ["int", "Số nguyên"], ["decimal", "Số thập phân"], ["date", "Ngày"], ["time", "Giờ"], ["enum", "Danh sách lựa chọn đơn"], ["pass_fail", "Đạt / Không đạt"], ["master_ref", "Liên kết Master"]],
  "widget": [["input_text", "Ô văn bản một dòng"], ["textarea", "Ô văn bản nhiều dòng"], ["input_number", "Ô nhập số"], ["input_date", "Ô chọn ngày"], ["input_time", "Ô chọn giờ"], ["select", "Danh sách thả xuống"], ["buttons", "Nút chọn trực tiếp"]],
  "fits": {"text": ["input_text", "textarea"], "longtext": ["textarea"], "int": ["input_number"], "decimal": ["input_number"], "date": ["input_date"], "time": ["input_time"], "enum": ["select", "buttons"], "pass_fail": ["buttons", "select"], "master_ref": ["select"]},
  "class": [["SYSTEM", "Trường hệ thống (được bảo vệ)"], ["BUSINESS", "Trường nghiệp vụ mở rộng"]],
  "field_status": [["DRAFT", "Chưa phát hành"], ["ACTIVE", "Đang dùng"], ["RETIRED", "Ngừng dùng"]],
  "status": [["DRAFT", "Nháp"], ["REVIEW", "Chờ kiểm tra"], ["CHECKED", "Đã kiểm tra, chờ phát hành"], ["EFFECTIVE", "Đang hiệu lực"], ["SUPERSEDED", "Đã thay thế"]]}'::jsonb $$;
create function qaf.cfg_name(p_kind text, p_code text) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select coalesce((select x ->> 1 from jsonb_array_elements(cfg_names() -> p_kind) x where x ->> 0 = p_code), p_code) $$;
create function qaf.fits(p_type text, p_widget text) returns boolean language sql immutable set search_path to qaf, pg_temp as $$ select coalesce(cfg_names() -> 'fits' -> p_type ? p_widget, false) $$;
create function qaf.norm(v text) returns text language sql immutable set search_path to qaf, pg_temp as $$ select squash(normalize(v, NFC)) $$;   -- hai cach go cung mot chu tieng Viet la mot
create function qaf.usernames(p_ids jsonb) returns text language sql stable set search_path to qaf, pg_temp as $$
  select string_agg(username, ', ' order by username collate "C") from auth_user where to_jsonb(id) in (select x from jsonb_array_elements(p_ids) x) $$;
create function qaf.cfg_open(p_ok boolean, p_row integer, p_seen text) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  if p_ok is not true then perform refuse('Phiên bản không ở trạng thái phù hợp. Hãy tải lại trang.', 'STALE'); end if;
  if p_row::text is distinct from p_seen then perform refuse('Phiên bản đã được người khác thay đổi sau khi bạn mở. Hãy tải lại trang.', 'CHANGED'); end if;
end $$;
create function qaf.cfg_self(p_user integer, p_author integer, p_writers jsonb) returns boolean language sql immutable set search_path to '' as $$ select p_author is not distinct from p_user or p_writers @> to_jsonb(p_user) $$;

-- ---------------------------------------------------------------- Noi dang dung mot truong
create function qaf.field_structures(p_key text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('type', s.type_prefix, 'scope', coalesce(g.master_code, 'chung'), 'no', s.version_no, 'name', structure_name(s.id), 'group', g.name, 'status', cfg_name('status', s.status)) order by s.type_prefix collate "C", s.group_id, s.version_no desc), '[]')
    from master_schema_version s left join master_item g on g.id = s.group_id where s.status <> 'SUPERSEDED' and s.fields @> jsonb_build_array(jsonb_build_object('key', p_key)) $$;
create function qaf.field_forms(p_key text) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', g.form_code || ' ' || f.version_label, 'status', f.status) order by g.form_code collate "C", f.id), '[]')
    from form_version f join form g on g.id = f.form_id where f.status not in ('SUPERSEDED', 'RETIRED') and exists (select 1 from form_items(f) i where i.key = p_key and i.kind <> 'auto') $$;

-- ---------------------------------------------------------------- Kiem tra cau hinh mot truong
create function qaf.name_conflict(p_label text, p_field bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select z.t from (
    (select 1 as n, format('Đã có trường cùng tên: %s. Hãy dùng lại trường đó hoặc đặt tên khác.', b.field_key) as t from field_version v join field_library b on b.id = v.field_id
      where v.status <> 'SUPERSEDED' and b.status <> 'RETIRED' and b.id is distinct from p_field and fold(norm(v.label)) = fold(norm(p_label)) order by v.version_no desc, v.id limit 1)
    union all
    (select 2, format('“%s” đã là %s %s trong Master Data; không tạo trùng trong thư viện trường.', m.name, case m.type_prefix when 'PAR' then 'chỉ tiêu kiểm tra (PAR)' else 'đơn vị tính (UOM)' end, m.master_code) from master_item m
      where m.type_prefix in ('PAR', 'UOM') and m.status <> 'RETIRED' and fold(norm(m.name)) = fold(norm(p_label)) order by m.type_prefix collate "C", m.master_code collate "C" limit 1)) z order by z.n limit 1 $$;

create function qaf.field_config(p_type text, p_field bigint, p jsonb, out v jsonb, out errs jsonb) language plpgsql stable set search_path to qaf, pg_temp as $$
declare t text; k text; x jsonb; r jsonb := '{}'; o jsonb := '[]'; c text; l text; codes text[] := '{}'; labels text[] := '{}'; bad text; d record; m master_item;
begin
  errs := '{}';
  v := jsonb_build_object('label', norm(p ->> 'label'), 'group_name', norm(p ->> 'group_name'), 'description', strip(normalize(p ->> 'description', NFC)), 'change_note', strip(normalize(p ->> 'change_note', NFC)),
    'widget', coalesce(strip(p ->> 'widget'), cfg_names() -> 'fits' -> p_type ->> 0), 'uom', null, 'decimals', null, 'master_type', null);
  if v ->> 'label' is null then errs := errs || '{"label": "Tên trường không được để trống."}'; elsif length(v ->> 'label') > 200 then errs := errs || '{"label": "Tên trường tối đa 200 ký tự."}';
  else t := name_conflict(v ->> 'label', p_field); if t is not null then errs := errs || jsonb_build_object('label', t); end if; end if;
  if v ->> 'group_name' is null or length(v ->> 'group_name') > 100 then errs := errs || '{"group_name": "Hãy chọn hoặc nhập nhóm (tối đa 100 ký tự)."}'; end if;
  if not fits(p_type, v ->> 'widget') then errs := errs || '{"widget": "Cách hiển thị này không phù hợp với kiểu dữ liệu."}'; end if;
  if p_type in ('int', 'decimal') then
    t := strip(p ->> 'uom');
    if t is not null then
      select * into m from master_item where master_code = t and type_prefix = 'UOM' and status = 'ACTIVE';
      if m.id is null then errs := errs || '{"uom": "Đơn vị phải là UOM đang dùng trong Master Data."}'; else v := v || jsonb_build_object('uom', m.id); end if;
    end if;
    if p_type = 'decimal' then
      if coalesce(strip(p ->> 'decimals'), '') !~ '^[0-6]$' then errs := errs || '{"decimals": "Số chữ số thập phân: nhập 0 đến 6."}'; else v := v || jsonb_build_object('decimals', strip(p ->> 'decimals')::integer); end if;
    end if;
    foreach k in array array['min', 'max'] loop
      t := strip(p ->> k);
      if t is null then continue; end if;
      if t !~ (case p_type when 'int' then '^-?[0-9]{1,15}$' else '^-?[0-9]{1,12}([.,][0-9]{1,12})?$' end) then errs := errs || jsonb_build_object(k, 'Giới hạn phải là số hợp lệ' || case p_type when 'int' then ' nguyên.' else '.' end);
      else r := r || jsonb_build_object(k, num(replace(t, ',', '.')::numeric)); end if;
    end loop;
    if (r ->> 'min')::numeric > (r ->> 'max')::numeric then errs := errs || '{"max": "Giá trị lớn nhất phải ≥ giá trị nhỏ nhất."}'; end if;
  elsif p_type = 'date' then
    foreach k in array array['min', 'max'] loop
      select * into d from parse_day(p ->> k);
      if d.error is not null then errs := errs || jsonb_build_object(k, 'Giới hạn phải là ngày hợp lệ dạng dd/mm/yyyy (ví dụ 31/01/2026).'); elsif d.d is not null then r := r || jsonb_build_object(k, d.d); end if;
    end loop;
    if r ->> 'min' > r ->> 'max' then errs := errs || '{"max": "Ngày muộn nhất phải sau hoặc bằng ngày sớm nhất."}'; end if;
  elsif p_type = 'text' then
    foreach k in array array['min_length', 'max_length'] loop
      t := strip(p ->> k);
      if t is null then continue; end if;
      if t !~ '^[0-9]{1,5}$' or t ~ '^0+$' then errs := errs || jsonb_build_object(k, 'Nhập số nguyên từ 1.'); else r := r || jsonb_build_object(k, t::integer); end if;
    end loop;
    if (r ->> 'min_length')::integer > (r ->> 'max_length')::integer then errs := errs || '{"max_length": "Độ dài lớn nhất phải ≥ độ dài nhỏ nhất."}'; end if;
  elsif p_type = 'enum' then
    for x in select z.x from jsonb_array_elements(case when jsonb_typeof(p -> 'options') = 'array' then p -> 'options' else '[]' end) with ordinality z(x, n) order by z.n loop
      c := coalesce(upper(strip(x ->> 'code') collate "und-x-icu"), ''); l := coalesce(norm(x ->> 'label'), '');
      if c = '' and l = '' then continue; end if;
      if c !~ '^[A-Z0-9][A-Z0-9_]{0,29}$' then bad := format('Mã lựa chọn “%s” không hợp lệ: dùng A–Z, 0–9, gạch dưới, tối đa 30 ký tự.', c);
      elsif l = '' then bad := format('Lựa chọn %s chưa có nhãn.', c);
      elsif c = any(codes) or fold(l) = any(labels) then bad := format('Lựa chọn %s — %s bị trùng mã hoặc nhãn.', c, l); end if;
      codes := codes || c; labels := labels || fold(l);
      o := o || jsonb_build_object('code', c, 'label', l, 'active', coalesce((x ->> 'active')::boolean, true));
    end loop;
    if bad is null and not exists (select 1 from jsonb_array_elements(o) z where (z ->> 'active')::boolean) then bad := 'Danh sách cần ít nhất một lựa chọn đang dùng.'; end if;
    if bad is not null then errs := errs || jsonb_build_object('options', bad); end if;
  elsif p_type = 'master_ref' then
    if exists (select 1 from master_type where prefix = p ->> 'master_type' and is_enabled) then v := v || jsonb_build_object('master_type', p ->> 'master_type'); else errs := errs || '{"master_type": "Hãy chọn loại Master liên kết."}'; end if;
  end if;
  v := v || jsonb_build_object('validation', r, 'options', o);
end $$;

-- Phien ban moi khong duoc lam doi nghia gia tri da luu theo phien ban dang hieu luc.
create function qaf.field_blocks(v qaf.field_version) returns text[] language plpgsql stable set search_path to qaf, pg_temp as $$
declare p text[] := '{}'; o field_version; t text;
begin
  select format('Đơn vị %s không còn được sử dụng.', m.master_code) into t from master_item m where m.id = v.uom_id and m.status <> 'ACTIVE';
  if t is not null then p := p || t; end if;
  if exists (select 1 from master_type where prefix = v.master_type and not is_enabled) then p := p || format('Loại Master %s không còn được sử dụng.', v.master_type); end if;
  t := name_conflict(v.label, v.field_id);
  if t is not null then p := p || t; end if;
  select * into o from field_version where field_id = v.field_id and status = 'EFFECTIVE';
  if o.id is null then return p; end if;
  if o.master_type is distinct from v.master_type then p := p || 'Không được đổi loại Master liên kết. Hãy tạo trường mới.'::text; end if;
  if o.uom_id is distinct from v.uom_id then p := p || 'Không được đổi đơn vị vì giá trị đã lưu sẽ sai nghĩa. Hãy tạo trường mới.'::text; end if;
  if v.decimals < o.decimals then p := p || format('Không được giảm độ chính xác (%s → %s chữ số thập phân).', o.decimals, v.decimals); end if;
  select string_agg(z.c, ', ' order by z.c collate "C") into t from (select x ->> 'code' as c from jsonb_array_elements(o.options) x except select x ->> 'code' from jsonb_array_elements(v.options) x) z;
  if t is not null then p := p || format('Không được xóa mã lựa chọn đã phát hành (%s). Hãy chuyển sang “Ngừng dùng”.', t); end if;
  return p;
end $$;

create function qaf.field_facts(v qaf.field_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('label', v.label, 'description', v.description, 'group_name', v.group_name, 'widget', v.widget, 'decimals', v.decimals, 'options', v.options, 'validation', v.validation, 'change_note', v.change_note,
    'version', v.version_no, 'status', v.status, 'uom', (select m.master_code from master_item m where m.id = v.uom_id), 'master_type', v.master_type) $$;

-- ---------------------------------------------------------------- Doc thu vien truong
create function qaf.field_unit(v qaf.field_version) returns text language sql stable set search_path to qaf, pg_temp as $$ select coalesce(unit_name(v.uom_id), '') $$;
create function qaf.field_say(p_key text, v jsonb) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select case when v is null or v in ('null', '""', '[]', '{}') then '—'
    when p_key = 'options' then (select string_agg((o.x ->> 'code') || ' — ' || (o.x ->> 'label') || case when coalesce((o.x ->> 'active')::boolean, true) then '' else ' (ngừng)' end, '; ' order by o.n) from jsonb_array_elements(v) with ordinality o(x, n))
    when p_key = 'validation' then (select string_agg(case r.key when 'min' then 'Từ' when 'max' then 'Đến' when 'min_length' then 'Độ dài nhỏ nhất' when 'max_length' then 'Độ dài lớn nhất' else r.key end || ' ' || regexp_replace(r.value, '^(\d{4})-(\d\d)-(\d\d)$', '\3/\2/\1'), '; ' order by r.key like '%length', r.key desc) from jsonb_each_text(v) r)
    when p_key = 'status' then coalesce(nullif(cfg_name('status', v #>> '{}'), v #>> '{}'), cfg_name('field_status', v #>> '{}'))
    when p_key in ('widget', 'data_type') then cfg_name(replace(p_key, 'data_', ''), v #>> '{}') else v #>> '{}' end $$;
create function qaf.field_lines(b jsonb, a jsonb) returns jsonb language sql immutable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(z.l || ': ' || case when b ? z.k and b -> z.k <> a -> z.k then field_say(z.k, b -> z.k) || ' → ' else '' end || field_say(z.k, a -> z.k) order by z.n), '[]')
    from (values (1, 'version', 'Phiên bản'), (2, 'status', 'Trạng thái'), (3, 'label', 'Tên'), (4, 'description', 'Mô tả'), (5, 'group_name', 'Nhóm'), (6, 'widget', 'Cách hiển thị'), (7, 'uom', 'Đơn vị'), (8, 'decimals', 'Số chữ số thập phân'), (9, 'options', 'Lựa chọn'),
      (10, 'master_type', 'Loại Master'), (11, 'validation', 'Giới hạn'), (12, 'data_type', 'Kiểu dữ liệu'), (13, 'change_note', 'Ghi chú thay đổi'), (14, 'reason', 'Lý do')) z(n, k, l)
   where a ? z.k and (coalesce(b, '{}') <> '{}' or a -> z.k not in ('null', '""', '[]', '{}')) $$;
create function qaf.field_groups() returns jsonb language sql stable set search_path to qaf, pg_temp as $$ select coalesce(jsonb_agg(z.g order by plain(z.g)), '[]') from (select distinct group_name as g from field_version where status <> 'SUPERSEDED') z $$;
create function qaf.shown_field(p_field bigint) returns qaf.field_version language sql stable set search_path to qaf, pg_temp as $$ select * from field_version where field_id = p_field order by status = 'EFFECTIVE' desc, version_no desc limit 1 $$;

-- p {q, type, cls, status, group, wait, page}
create function public.qaf_fields(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare me integer := need('fieldlib.view_fielddefinition'); q text := strip(p ->> 'q'); ids bigint[]; n integer; pg integer; pages integer; rows_ jsonb;
begin
  ids := array(select b.id from field_library b where (q is null or has(b.field_key, q) or exists (select 1 from field_version v where v.field_id = b.id and (has_plain(v.label, q) or has_plain(v.description, q))))
      and (strip(p ->> 'type') is null or b.data_type = p ->> 'type') and (strip(p ->> 'cls') is null or b.field_class = p ->> 'cls') and (strip(p ->> 'status') is null or b.status = p ->> 'status')
      and (strip(p ->> 'group') is null or exists (select 1 from field_version v where v.field_id = b.id and v.status <> 'SUPERSEDED' and v.group_name = p ->> 'group'))
      and (strip(p ->> 'wait') is null or exists (select 1 from field_version v where v.field_id = b.id and v.status = p ->> 'wait')) order by b.field_class collate "C", b.field_key collate "C");
  n := cardinality(ids); pages := greatest(1, ceil(n / 20.0)::integer); pg := least(greatest(case when p ->> 'page' ~ '^\d{1,6}$' then (p ->> 'page')::integer else 1 end, 1), pages);
  select coalesce(jsonb_agg(jsonb_build_object('key', b.field_key, 'label', v.label, 'group', v.group_name, 'type', cfg_name('type', b.data_type), 'unit', field_unit(v), 'master_type', v.master_type, 'widget', cfg_name('widget', v.widget), 'cls', b.field_class, 'status', b.status,
      'status_name', cfg_name('field_status', b.status), 'no', v.version_no, 'open', (select jsonb_build_object('no', w.version_no, 'status', w.status, 'name', cfg_name('status', w.status)) from field_version w where w.field_id = b.id and w.status in ('DRAFT', 'REVIEW', 'CHECKED'))) order by i.n), '[]')
    into rows_ from unnest(ids[(pg - 1) * 20 + 1 : pg * 20]) with ordinality i(id, n) join field_library b on b.id = i.id cross join lateral shown_field(b.id) v;
  return jsonb_build_object('rows', rows_, 'total', n, 'page', pg, 'pages', pages, 'names', cfg_names(), 'groups', field_groups(), 'can_create', has_perm(me, 'fieldlib.add_fielddefinition'));
end $$;

-- p {key, v: so phien ban, bo trong la ban dang hieu luc hoac ban moi nhat}
create function public.qaf_field(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare me integer := need('fieldlib.view_fielddefinition'); b field_library; v field_version; w field_version; live boolean; wrote boolean; ed boolean; ck boolean; rl boolean; use_s jsonb; use_f jsonb;
begin
  select * into b from field_library where field_key = p ->> 'key';
  if b.id is not null then if strip(p ->> 'v') is null then v := shown_field(b.id); else select * into v from field_version where field_id = b.id and version_no::text = p ->> 'v'; end if; end if;
  if v.id is null then perform refuse('Không tìm thấy trường.', 'NOT_FOUND'); end if;
  select * into w from field_version where field_id = b.id and status in ('DRAFT', 'REVIEW', 'CHECKED');
  live := b.field_class <> 'SYSTEM' and b.status <> 'RETIRED'; wrote := w.id is not null and cfg_self(me, w.created_by, w.contributors);
  ed := live and has_perm(me, 'fieldlib.change_fieldversion'); ck := live and has_perm(me, 'fieldlib.check_field'); rl := live and has_perm(me, 'fieldlib.release_field');
  return jsonb_build_object('key', b.field_key, 'type', b.data_type, 'type_name', cfg_name('type', b.data_type), 'system', b.field_class = 'SYSTEM', 'cls_name', cfg_name('class', b.field_class), 'status', b.status, 'status_name', cfg_name('field_status', b.status),
    'author', username(b.created_by), 'at', b.created_at, 'retired', case when b.status = 'RETIRED' then jsonb_build_object('user', username(b.retired_by), 'at', b.retired_at, 'reason', b.retired_reason) end,
    'v', field_facts(v) || jsonb_build_object('no', v.version_no, 'status_name', cfg_name('status', v.status), 'widget_name', cfg_name('widget', v.widget), 'unit', field_unit(v), 'uom_name', (select m.master_code || ' — ' || m.name from master_item m where m.id = v.uom_id), 'master_name', (select t.prefix || ' — ' || t.name from master_type t where t.prefix = v.master_type),
      'rules', field_say('validation', v.validation), 'options', v.options, 'choices', field_choices(b.data_type, v.options, v.master_type, null, v.id), 'author', username(v.created_by), 'editor', username(v.updated_by), 'updated_at', v.updated_at,
      'checker', username(v.checked_by), 'checked_at', v.checked_at, 'releaser', username(v.released_by), 'released_at', v.released_at),
    'versions', (select jsonb_agg(jsonb_build_object('no', x.version_no, 'status', x.status, 'name', cfg_name('status', x.status)) order by x.version_no desc) from field_version x where x.field_id = b.id),
    'work', case when w.id is not null then jsonb_build_object('no', w.version_no, 'status', w.status, 'name', cfg_name('status', w.status), 'row_version', w.row_version) end,
    'can', jsonb_build_object('edit', w.status = 'DRAFT' and ed, 'check', w.status = 'REVIEW' and ck and not wrote, 'release', w.status = 'CHECKED' and rl and not wrote, 'return', w.status in ('REVIEW', 'CHECKED') and (ck or rl or ed),
      'self', wrote and (w.status = 'REVIEW' and ck or w.status = 'CHECKED' and rl), 'new', w.id is null and b.status = 'ACTIVE' and live and has_perm(me, 'fieldlib.add_fieldversion'), 'retire', live and has_perm(me, 'fieldlib.retire_field')),
    'used_in', field_structures(b.field_key), 'used_forms', field_forms(b.field_key),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'user', a.username, 'action', case a.action when 'CREATE' then 'Tạo' when 'UPDATE' then 'Sửa' when 'STATUS' then 'Đổi trạng thái' else a.action end, 'lines', field_lines(a.before, a.after)) order by a.id desc), '[]')
      from (select * from audit_log where entity = 'field_library' and entity_id = b.field_key order by id desc limit 100) a));
end $$;

-- Thu mot gia tri dung nhu khi nhap that; khong luu gi. p {key, v, raw}
create function public.qaf_field_try(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare b field_library; v field_version; c record;
begin
  perform need('fieldlib.view_fielddefinition');
  select * into b from field_library where field_key = p ->> 'key';
  select * into v from field_version where field_id = b.id and version_no::text = p ->> 'v';
  if v.id is null then perform refuse('Không tìm thấy trường.', 'NOT_FOUND'); end if;
  select * into c from clean_value(b.data_type, v.widget, v.decimals, v.options, v.validation, v.master_type, p ->> 'raw');
  return jsonb_build_object('value', c.val, 'text', value_text(v.id, c.val), 'error', c.error);
end $$;

-- Trang soan truong. p {} truong moi; {key} ban nhap cua truong
create function public.qaf_field_form(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare b field_library; v field_version; d jsonb;
begin
  perform need(case when p ? 'key' then 'fieldlib.change_fieldversion' else 'fieldlib.add_fielddefinition' end);
  if p ? 'key' then
    select * into b from field_library where field_key = p ->> 'key';
    if b.id is null then perform refuse('Không tìm thấy trường.', 'NOT_FOUND'); end if;
    select * into v from field_version where field_id = b.id and status = 'DRAFT';
    if v.id is null or b.field_class = 'SYSTEM' or b.status = 'RETIRED' then perform refuse('Trường không có phiên bản Nháp để sửa. Phiên bản đã phát hành không sửa được: hãy tạo phiên bản mới.', 'STALE'); end if;
    d := field_facts(v) || v.validation || jsonb_build_object('key', b.field_key, 'data_type', b.data_type, 'type_name', cfg_name('type', b.data_type), 'row_version', v.row_version, 'no', v.version_no);
  end if;
  return jsonb_build_object('d', d, 'names', cfg_names(), 'types', '["text", "int", "decimal", "date", "enum", "master_ref"]'::jsonb, 'groups', field_groups(),
    'uoms', (select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.master_code || ' — ' || m.name) order by m.master_code collate "C"), '[]') from master_item m where m.type_prefix = 'UOM' and m.status = 'ACTIVE'),
    'masters', (select coalesce(jsonb_agg(jsonb_build_array(t.prefix, t.prefix || ' — ' || t.name) order by t.sort_order, t.prefix), '[]') from master_type t where t.is_enabled));
end $$;

-- ---------------------------------------------------------------- Ghi thu vien truong
create function qaf.lock_field(p_key text) returns qaf.field_library language plpgsql set search_path to qaf, pg_temp as $$
declare b field_library;
begin
  select * into b from field_library where field_key = p_key for update;
  if b.id is null then perform refuse('Không tìm thấy trường.', 'NOT_FOUND'); end if;
  if b.field_class = 'SYSTEM' then perform refuse('Trường hệ thống được bảo vệ, không sửa được từ thư viện.'); end if;
  if b.status = 'RETIRED' then perform refuse('Trường đã ngừng dùng, không thay đổi được nữa.'); end if;
  return b;
end $$;

-- p {key, row_version, values}: luu ban nhap; {values: {field_key, data_type, ...}}: truong moi
create function public.qaf_field_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need(case when p ? 'key' then 'fieldlib.change_fieldversion' else 'fieldlib.add_fielddefinition' end); f jsonb := coalesce(p -> 'values', '{}'); b field_library; v field_version; c record; was jsonb; x jsonb; k text := coalesce(strip(f ->> 'field_key'), ''); errs jsonb := '{}'; s text;
begin
  perform need_core();
  perform 1 from core_head for update;
  if p ? 'key' then
    b := lock_field(p ->> 'key');
    select * into v from field_version where field_id = b.id and status = 'DRAFT' for update;
    if v.id is null then perform refuse('Trường không có phiên bản Nháp để sửa. Phiên bản đã phát hành không sửa được: hãy tạo phiên bản mới.', 'STALE'); end if;
    perform cfg_open(true, v.row_version, p ->> 'row_version');
    select * into c from field_config(b.data_type, b.id, f);
    perform refuse_fields(c.errs);
    was := field_facts(v);
    update field_version set label = c.v ->> 'label', description = c.v ->> 'description', group_name = c.v ->> 'group_name', widget = c.v ->> 'widget', uom_id = (c.v ->> 'uom')::bigint, decimals = (c.v ->> 'decimals')::integer, options = c.v -> 'options', master_type = c.v ->> 'master_type',
      validation = c.v -> 'validation', change_note = c.v ->> 'change_note', contributors = case when contributors @> to_jsonb(me) then contributors else contributors || to_jsonb(me) end, updated_by = me, updated_at = clock_timestamp(), row_version = row_version + 1 where id = v.id returning * into v;
    x := changed(was, field_facts(v));
    if x -> 1 <> '{}' then perform audit(me, 'UPDATE', 'field_library', b.field_key, x -> 0, jsonb_build_object('version', v.version_no) || (x -> 1)); end if;
    return jsonb_build_object('key', b.field_key, 'text', 'Đã lưu bản nháp.');
  end if;
  if f ->> 'data_type' is null or f ->> 'data_type' not in ('text', 'int', 'decimal', 'date', 'enum', 'master_ref') then perform refuse_fields('{"data_type": "Hãy chọn một trong sáu kiểu dữ liệu được phép."}'); end if;
  if k <> '' and k !~ '^[a-z][a-z0-9_]{1,39}$' then errs := '{"field_key": "Mã trường: 2–40 ký tự, chữ thường không dấu, số và gạch dưới; bắt đầu bằng chữ (ví dụ do_day_thanh)."}';
  elsif k = any(array['id', 'uid', 'pk', 'record_code', 'record_uid', 'revision_no', 'form_version', 'status', 'row_version', 'attrs', 'extra', 'created_at', 'created_by', 'updated_at', 'updated_by', 'master_code', 'standard_set_version', 'rule_version',
      'name', 'short_name', 'external_code', 'valid_from', 'valid_to', 'group', 'type', 'schema', 'site_note', 'pkg_kind', 'org_role', 'symbol', 'category']) then errs := jsonb_build_object('field_key', format('“%s” là tên dành riêng của hệ thống.', k));
  elsif exists (select 1 from field_library where field_key = k) then errs := jsonb_build_object('field_key', format('Mã trường “%s” đã tồn tại (mã không bao giờ dùng lại, kể cả trường đã ngừng).', k)); end if;
  select * into c from field_config(f ->> 'data_type', null, f);
  perform refuse_fields(errs || c.errs);
  while k = '' or exists (select 1 from field_library where field_key = k) loop k := replace(lower(new_code('FLD')), '-', '_'); end loop;
  insert into field_library (field_key, data_type, created_by) values (k, f ->> 'data_type', me) returning * into b;
  insert into field_version (field_id, version_no, label, description, group_name, widget, uom_id, decimals, options, master_type, validation, change_note, contributors, created_by, updated_by)
    values (b.id, 1, c.v ->> 'label', c.v ->> 'description', c.v ->> 'group_name', c.v ->> 'widget', (c.v ->> 'uom')::bigint, (c.v ->> 'decimals')::integer, c.v -> 'options', c.v ->> 'master_type', c.v -> 'validation', c.v ->> 'change_note', jsonb_build_array(me), me, me) returning * into v;
  perform audit(me, 'CREATE', 'field_library', k, null, jsonb_build_object('data_type', b.data_type) || field_facts(v));
  return jsonb_build_object('key', k, 'text', format('Đã tạo trường %s (V1, Nháp). Hãy xem trước rồi gửi kiểm tra.', k));
exception when unique_violation or check_violation then
  get stacked diagnostics s = constraint_name; perform db_refusal(s, sqlerrm); return null;
end $$;

-- p {key, action: submit | return | check | release | new | retire, row_version, reason}
create function public.qaf_field_action(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('fieldlib.view_fielddefinition'); act text := p ->> 'action'; b field_library; v field_version; o field_version; t record; why text := norm(p ->> 'reason'); u jsonb; s text;
begin
  perform need_core();
  if act = 'new' then
    perform wants(has_perm(me, 'fieldlib.add_fieldversion'));
    perform 1 from core_head for update;
    b := lock_field(p ->> 'key');
    select * into o from field_version where field_id = b.id and status = 'EFFECTIVE';
    if o.id is null or exists (select 1 from field_version where field_id = b.id and status in ('DRAFT', 'REVIEW', 'CHECKED')) then perform refuse('Chỉ tạo phiên bản mới khi trường đang có phiên bản hiệu lực và chưa có phiên bản nào đang soạn.'); end if;
    insert into field_version (field_id, version_no, label, description, group_name, widget, uom_id, decimals, options, master_type, validation, contributors, created_by, updated_by)
      select b.id, (select max(version_no) + 1 from field_version where field_id = b.id), o.label, o.description, o.group_name, o.widget, o.uom_id, o.decimals, o.options, o.master_type, o.validation, jsonb_build_array(me), me, me returning * into v;
    perform audit(me, 'CREATE', 'field_library', b.field_key, null, field_facts(v));
    return jsonb_build_object('text', 'Đã tạo phiên bản Nháp mới từ phiên bản đang hiệu lực.');
  elsif act = 'retire' then
    perform wants(has_perm(me, 'fieldlib.retire_field'));
    if why is null then perform refuse('Bắt buộc ghi lý do ngừng dùng.'); end if;
    perform 1 from core_head for update;
    b := lock_field(p ->> 'key');
    u := field_structures(b.field_key);
    if u <> '[]' then perform refuse(format('Trường đang dùng trong cấu trúc Master: %s. Hãy phát hành cấu trúc mới không có trường này trước.', (select string_agg(z.x ->> 'name', ', ' order by z.n) from jsonb_array_elements(u) with ordinality z(x, n)))); end if;
    u := field_forms(b.field_key);
    if u <> '[]' then perform refuse(format('Trường đang dùng trong biểu mẫu: %s. Hãy phát hành phiên bản biểu mẫu mới không có trường này trước.', (select string_agg(z.x ->> 'name', ', ' order by z.n) from jsonb_array_elements(u) with ordinality z(x, n)))); end if;
    update field_library set status = 'RETIRED', retired_by = me, retired_at = clock_timestamp(), retired_reason = why where id = b.id;
    perform audit(me, 'STATUS', 'field_library', b.field_key, jsonb_build_object('status', b.status), jsonb_build_object('status', 'RETIRED', 'reason', why));
    return jsonb_build_object('text', 'Đã ngừng dùng trường. Lịch sử vẫn được giữ.');
  end if;
  select * into t from (values ('submit', array['DRAFT'], 'REVIEW', array['change_fieldversion'], 'Đã gửi kiểm tra.'), ('return', array['REVIEW', 'CHECKED'], 'DRAFT', array['check_field', 'release_field', 'change_fieldversion'], 'Đã trả về Nháp.'),
    ('check', array['REVIEW'], 'CHECKED', array['check_field'], 'Đã xác nhận kiểm tra.'), ('release', array['CHECKED'], 'EFFECTIVE', array['release_field'], 'Đã phê duyệt và phát hành. Phiên bản này đang hiệu lực.')) z(a, src, dst, perms, say) where z.a = act;
  if not found then perform refuse('Hành động không hợp lệ.'); end if;
  perform wants(exists (select 1 from unnest(t.perms) z(x) where has_perm(me, 'fieldlib.' || z.x)));
  perform 1 from core_head for update;
  b := lock_field(p ->> 'key');
  select * into v from field_version where field_id = b.id and status = any(t.src) for update;
  perform cfg_open(v.id is not null, v.row_version, p ->> 'row_version');
  if act in ('check', 'release') and cfg_self(me, v.created_by, v.contributors) then perform refuse('Bạn đã soạn hoặc sửa phiên bản này nên không được tự kiểm tra/phê duyệt. Cần người khác thực hiện.', 'NOT_ALLOWED'); end if;
  if act <> 'return' then perform refuse_all(field_blocks(v)); end if;
  if act = 'release' then
    for o in select * from field_version where field_id = b.id and status = 'EFFECTIVE' for update loop
      update field_version set status = 'SUPERSEDED', row_version = row_version + 1 where id = o.id;
      perform audit(me, 'STATUS', 'field_library', b.field_key, jsonb_build_object('version', o.version_no, 'status', 'EFFECTIVE'), jsonb_build_object('version', o.version_no, 'status', 'SUPERSEDED'));
    end loop;
  end if;
  update field_version set status = t.dst, row_version = row_version + 1, checked_by = case act when 'check' then me when 'return' then null else checked_by end, checked_at = case act when 'check' then clock_timestamp() when 'return' then null else checked_at end,
    released_by = case act when 'release' then me else released_by end, released_at = case act when 'release' then clock_timestamp() else released_at end where id = v.id;
  if act = 'release' and b.status <> 'ACTIVE' then update field_library set status = 'ACTIVE' where id = b.id; end if;
  perform audit(me, 'STATUS', 'field_library', b.field_key, jsonb_build_object('version', v.version_no, 'status', v.status), jsonb_build_object('version', v.version_no, 'status', t.dst) || case when why is not null then jsonb_build_object('reason', why) else '{}' end);
  return jsonb_build_object('text', t.say);
exception when unique_violation or check_violation then
  get stacked diagnostics s = constraint_name; perform db_refusal(s, sqlerrm); return null;
end $$;

-- ================================================================ Cau truc danh muc
-- p {type, scope: 'chung' hoac ma nhom}
create function qaf.structure_scope(p jsonb, out t qaf.master_type, out g qaf.master_item) language plpgsql stable set search_path to qaf, pg_temp as $$
begin
  t := master_type_of(p ->> 'type');
  if coalesce(p ->> 'scope', 'chung') <> 'chung' then
    select * into g from master_item where master_code = p ->> 'scope' and type_prefix = t.group_type;
    if g.id is null then perform refuse('Không tìm thấy nhóm này.', 'NOT_FOUND'); end if;
  end if;
end $$;
create function qaf.item_keys(p_type text) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array['master_code', 'name', 'short_name', 'external_code', 'status', 'valid_from', 'valid_to', 'note', 'group', 'type', 'schema'] || array(select a.key from system_attrs(p_type) a) $$;

-- Dong truong cua mot cau truc -> noi dung luu va loi theo ma truong ('' la loi chung).
create function qaf.structure_rows(p_type text, p_rows jsonb, p_complete boolean, out fields jsonb, out errs jsonb) language plpgsql stable set search_path to qaf, pg_temp as $$
declare r jsonb; k text; b record; w text; l text; nm text; c record; names text[] := '{}'; system_ text[] := item_keys(p_type); e text;
begin
  fields := '[]'; errs := '{}';
  for r in select z.x from jsonb_array_elements(p_rows) with ordinality z(x, n) order by z.n loop
    k := r ->> 'key'; e := null;
    select v.*, x.data_type, x.field_class, x.status as life into b from field_version v join field_library x on x.id = v.field_id where x.field_key = k and v.status = 'EFFECTIVE';
    if not found or b.life <> 'ACTIVE' then errs := errs || jsonb_build_object(k, format('Trường %s không tồn tại, chưa phát hành hoặc đã ngừng dùng.', k)); continue; end if;
    if b.field_class = 'SYSTEM' or k = any(system_) then errs := errs || jsonb_build_object(k, format('“%s” là trường hệ thống hoặc trường của phiếu kiểm tra, không đưa vào cấu trúc Master.', b.label)); continue; end if;
    if fields @> jsonb_build_array(jsonb_build_object('key', k)) then errs := errs || jsonb_build_object(k, format('Trường “%s” được chọn hai lần.', b.label)); continue; end if;
    w := coalesce(nullif(r ->> 'widget', ''), b.widget);
    if not fits(b.data_type, w) then errs := errs || jsonb_build_object(k, format('“%s”: cách hiển thị không phù hợp với kiểu %s.', b.label, cfg_name('type', b.data_type))); continue; end if;
    l := norm(r ->> 'label'); nm := coalesce(l, b.label);
    if length(l) > 200 then e := format('“%s”: tên hiển thị tối đa 200 ký tự.', b.label); elsif fold(nm) = any(names) then e := format('Tên hiển thị “%s” bị trùng trong cấu trúc.', nm); end if;
    names := names || fold(nm);
    select * into c from clean_value(b.data_type, w, b.decimals, b.options, b.validation, b.master_type, r ->> 'default');
    if c.error is not null then e := format('“%s”: giá trị mặc định không hợp lệ. %s', nm, c.error); elsif coalesce((r ->> 'readonly')::boolean, false) and c.val is null then e := format('“%s”: trường chỉ đọc cần có giá trị mặc định.', nm); end if;
    if e is not null then errs := errs || jsonb_build_object(k, e); end if;
    fields := fields || jsonb_build_object('key', k, 'fv', b.id, 'label', nullif(l, b.label), 'required', coalesce((r ->> 'required')::boolean, false), 'readonly', coalesce((r ->> 'readonly')::boolean, false), 'default', c.val, 'widget', w);
  end loop;
  if p_complete and p_rows = '[]' then errs := errs || '{"": "Cấu trúc cần ít nhất một trường."}'; end if;
end $$;

create function qaf.row_words(r jsonb) returns text language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(nullif(r ->> 'label', ''), v.label, r ->> 'key') || ' (' || case when (r ->> 'required')::boolean then 'bắt buộc' else 'tùy chọn' end || case when (r ->> 'readonly')::boolean then ', chỉ đọc' else '' end
      || case when nullif(r -> 'default', 'null') is not null then ', mặc định ' || coalesce(value_text(v.id, r -> 'default'), '—') else '' end || ', ' || fold(cfg_name('widget', r ->> 'widget')) || ')'
    from (select 1) z left join field_version v on v.id = (r ->> 'fv')::bigint $$;
create function qaf.structure_diff(a jsonb, b jsonb) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  with x as (select z.v ->> 'key' as k, z.v, z.n from jsonb_array_elements(coalesce(nullif(a, 'null'), '[]')) with ordinality z(v, n)), y as (select z.v ->> 'key' as k, z.v, z.n from jsonb_array_elements(coalesce(nullif(b, 'null'), '[]')) with ordinality z(v, n))
  select array(select q.t from (select 1 as g, y.n, 'Thêm: ' || row_words(y.v) as t from y where not exists (select 1 from x where x.k = y.k) union all select 2, x.n, 'Bỏ: ' || row_words(x.v) from x where not exists (select 1 from y where y.k = x.k)
    union all select 3, y.n, 'Đổi: ' || case when row_words(x.v) <> row_words(y.v) then row_words(x.v) || ' → ' || row_words(y.v) else row_words(y.v) || ' dùng phiên bản mới của trường trong thư viện' end from x join y on y.k = x.k where x.v <> y.v
    union all select 4, 0, 'Đổi thứ tự trường' where (select array_agg(x.k order by x.n) from x join y on y.k = x.k) is distinct from (select array_agg(x.k order by y.n) from x join y on y.k = x.k)) q order by q.g, q.n) $$;
create function qaf.structure_facts(s qaf.master_schema_version) returns jsonb language sql immutable set search_path to '' as $$ select jsonb_build_object('version', s.version_no, 'status', s.status, 'fields', s.fields, 'change_note', s.change_note) $$;
create function qaf.structure_lines(p_action text, b jsonb, a jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select to_jsonb(array['V' || coalesce(a ->> 'version', '') || case when p_action = 'STATUS' then ': ' || coalesce(cfg_name('status', b ->> 'status'), '') || ' → ' || coalesce(cfg_name('status', a ->> 'status'), '') else '' end]
    || case when a ? 'fields' then structure_diff(b -> 'fields', a -> 'fields') else '{}' end || case when a ->> 'reason' <> '' then array['Lý do: ' || (a ->> 'reason')] else '{}' end
    || case when a ->> 'change_note' <> '' and a ->> 'change_note' is distinct from b ->> 'change_note' then array['Ghi chú: ' || (a ->> 'change_note')] else '{}' end) $$;

-- Phat hanh ban nay thi cac doi tuong dang co the nao.
create function qaf.structure_impact(s qaf.master_schema_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('total', count(*), 'behind', count(*) filter (where z.old), 'missing', count(*) filter (where z.g -> 'missing' <> '[]'), 'invalid', count(*) filter (where z.g -> 'invalid' <> '[]')) from (
    select m.schema_version_id is distinct from s.id as old, case when m.schema_version_id is distinct from s.id then structure_gaps(coalesce(m.attrs, '{}'), s.id) end as g from master_item m where m.type_prefix = s.type_prefix and m.status <> 'RETIRED'
      and case when s.group_id is not null then m.group_id = s.group_id else not exists (select 1 from master_schema_version o where o.type_prefix = s.type_prefix and o.status = 'EFFECTIVE' and o.group_id = m.group_id) end) z $$;

create function public.qaf_structures(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare q text := strip(p ->> 'q');
begin
  perform need('masterdata.view_masterschemaversion');
  return (select coalesce(jsonb_agg(jsonb_build_object('type', t.prefix, 'name', t.name, 'grouped', t.group_type is not null, 'rows', z.rows_) order by t.sort_order, t.prefix), '[]') from master_type t cross join lateral (
    select jsonb_agg(jsonb_build_object('scope', r.code, 'name', r.name, 'inactive', r.inactive, 'items', r.n, 'eff', case when e.id is not null then jsonb_build_object('no', e.version_no, 'fields', jsonb_array_length(e.fields)) end,
        'work', case when o.id is not null then jsonb_build_object('no', o.version_no, 'status', o.status, 'name', cfg_name('status', o.status)) end) order by r.id nulls first) as rows_
      from (select null::bigint as id, 'chung' as code, case when t.group_type is null then 'Cấu trúc của loại' else 'Cấu trúc chung của loại' end as name, false as inactive, (select count(*) from master_item m where m.type_prefix = t.prefix and m.status <> 'RETIRED') as n
            union all select g.id, g.master_code, g.name, g.status <> 'ACTIVE', (select count(*) from master_item m where m.type_prefix = t.prefix and m.status <> 'RETIRED' and m.group_id = g.id) from master_item g where g.type_prefix = t.group_type and g.status <> 'RETIRED') r
      left join master_schema_version e on e.type_prefix = t.prefix and e.group_id is not distinct from r.id and e.status = 'EFFECTIVE' left join master_schema_version o on o.type_prefix = t.prefix and o.group_id is not distinct from r.id and o.status in ('DRAFT', 'REVIEW', 'CHECKED')
     where q is null or has_plain(t.name, q) or has_plain(t.prefix, q) or has_plain(r.name, q) or has_plain(r.code, q) or exists (select 1 from jsonb_array_elements(coalesce(e.fields, '[]') || coalesce(o.fields, '[]')) x where has_plain(x ->> 'label', q) or has_plain(x ->> 'key', q))) z
   where t.is_enabled and z.rows_ is not null);
end $$;

-- p {type, scope, v}
create function public.qaf_structure(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare me integer := need('masterdata.view_masterschemaversion'); c record; t master_type; g master_item; v master_schema_version; w master_schema_version; e master_schema_version; wrote boolean; ed boolean; ck boolean; rl boolean; scope_ text; gen bigint;
begin
  select * into c from structure_scope(p); t := c.t; g := c.g; scope_ := t.prefix || coalesce('/' || g.master_code, '');
  select * into e from master_schema_version where type_prefix = t.prefix and group_id is not distinct from g.id and status = 'EFFECTIVE';
  select * into w from master_schema_version where type_prefix = t.prefix and group_id is not distinct from g.id and status in ('DRAFT', 'REVIEW', 'CHECKED');
  select * into v from master_schema_version where type_prefix = t.prefix and group_id is not distinct from g.id and (strip(p ->> 'v') is null or version_no::text = p ->> 'v') order by status in ('DRAFT', 'REVIEW', 'CHECKED') desc, status = 'EFFECTIVE' desc, version_no desc limit 1;
  if v.id is null and strip(p ->> 'v') is not null then perform refuse('Không tìm thấy phiên bản này.', 'NOT_FOUND'); end if;
  wrote := w.id is not null and cfg_self(me, w.created_by, w.contributors); ed := has_perm(me, 'masterdata.change_masterschemaversion'); ck := has_perm(me, 'masterdata.check_schema'); rl := has_perm(me, 'masterdata.release_schema');
  if g.id is not null and v.id is null then gen := structure_for(t.prefix, null); end if;
  return jsonb_build_object('type', t.prefix, 'type_name', t.name, 'grouped', t.group_type is not null, 'group_name', g.name, 'scope', coalesce(g.master_code, 'chung'),
    'system', to_jsonb(array(select z.name from master_type z where z.prefix = t.group_type) || array['Mã', 'Tên', 'Tên viết tắt', 'Mã tham chiếu ngoài', 'Trạng thái', 'Hiệu lực từ / đến', 'Ghi chú'] || array(select a.label from system_attrs(t.prefix) a order by a.pos)),
    'versions', (select coalesce(jsonb_agg(jsonb_build_object('no', x.version_no, 'status', x.status, 'name', cfg_name('status', x.status)) order by x.version_no desc), '[]') from master_schema_version x where x.type_prefix = t.prefix and x.group_id is not distinct from g.id),
    'v', case when v.id is not null then jsonb_build_object('no', v.version_no, 'status', v.status, 'status_name', cfg_name('status', v.status), 'note', v.change_note, 'author', username(v.created_by), 'at', v.created_at, 'editor', username(v.updated_by), 'updated_at', v.updated_at, 'checker', username(v.checked_by), 'checked_at', v.checked_at, 'releaser', username(v.released_by), 'released_at', v.released_at,
      'fields', (select coalesce(jsonb_agg(jsonb_build_object('key', f.key, 'label', f.label, 'no', x.version_no, 'type', f.data_type, 'type_name', cfg_name('type', f.data_type), 'unit', f.unit, 'required', f.required, 'locked', f.locked, 'retired', f.retired, 'widget', f.widget, 'widget_name', cfg_name('widget', f.widget), 'value', coalesce(f.dflt #>> '{}', ''), 'default_text', value_text(f.fv, f.dflt),
        'options', field_choices(f.data_type, f.options, f.master_type, f.dflt, f.fv)) order by f.pos), '[]') from structure_fields(v.id) f join field_version x on x.id = f.fv),
      'impact', case when v.status <> 'SUPERSEDED' then structure_impact(v) end, 'diff', case when v.id = w.id and e.id is not null then jsonb_build_object('no', e.version_no, 'lines', to_jsonb(structure_diff(e.fields, v.fields))) end) end,
    'work', case when w.id is not null then jsonb_build_object('no', w.version_no, 'status', w.status, 'name', cfg_name('status', w.status), 'row_version', w.row_version) end, 'copy', structure_name(gen),
    'can', jsonb_build_object('edit', w.status = 'DRAFT' and ed, 'check', w.status = 'REVIEW' and ck and not wrote, 'release', w.status = 'CHECKED' and rl and not wrote, 'return', w.status in ('REVIEW', 'CHECKED') and (ck or rl or ed), 'self', wrote and (w.status = 'REVIEW' and ck or w.status = 'CHECKED' and rl),
      'new', w.id is null and has_perm(me, 'masterdata.add_masterschemaversion') and (g.id is null or g.status = 'ACTIVE')),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'user', a.username, 'action', case a.action when 'CREATE' then 'Tạo phiên bản' when 'UPDATE' then 'Sửa bản nháp' when 'STATUS' then 'Đổi trạng thái' else a.action end, 'lines', structure_lines(a.action, a.before, a.after)) order by a.id desc), '[]')
      from (select * from audit_log where entity = 'master_schema' and entity_id = scope_ order by id desc limit 100) a));
end $$;

-- Thu khai bao: khong luu gi. p {type, scope, v, values: {ma truong: chu}}
create function public.qaf_structure_try(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare c record; v_id bigint;
begin
  perform need('masterdata.view_masterschemaversion');
  select * into c from structure_scope(p);
  select id into v_id from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from (c.g).id and version_no::text = p ->> 'v';
  if v_id is null then perform refuse('Không tìm thấy phiên bản này.', 'NOT_FOUND'); end if;
  return (select coalesce(jsonb_object_agg(f.key, coalesce(q.error, case when q.val is null and f.required then 'Bắt buộc nhập.' end)), '{}') from structure_fields(v_id) f
    cross join lateral clean_value(f.data_type, f.widget, f.decimals, f.options, f.rules, f.master_type, p -> 'values' ->> f.key) q where not f.locked and (q.error is not null or q.val is null and f.required));
end $$;

create function public.qaf_structure_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare c record; v master_schema_version; keys_ text[];
begin
  perform need('masterdata.change_masterschemaversion');
  select * into c from structure_scope(p); keys_ := item_keys((c.t).prefix);
  select * into v from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from (c.g).id and status = 'DRAFT';
  if v.id is null then perform refuse('Không có bản nháp để sửa. Phiên bản đã phát hành không sửa được: hãy tạo phiên bản mới.', 'STALE'); end if;
  return jsonb_build_object('type', (c.t).prefix, 'type_name', (c.t).name, 'group_name', (c.g).name, 'scope', coalesce((c.g).master_code, 'chung'), 'no', v.version_no, 'row_version', v.row_version, 'note', v.change_note, 'names', cfg_names(), 'rows', v.fields,
    'spare', (select coalesce(jsonb_agg(jsonb_build_object('key', b.field_key, 'label', x.label, 'group', x.group_name, 'type', b.data_type, 'unit', field_unit(x), 'master_type', x.master_type, 'widget', x.widget, 'choices', case when b.data_type = 'enum' then field_choices('enum', x.options, null, null, x.id) end) order by plain(x.group_name), plain(x.label)), '[]')
      from field_version x join field_library b on b.id = x.field_id where x.status = 'EFFECTIVE' and b.status = 'ACTIVE' and b.field_class = 'BUSINESS' and b.field_key <> all(keys_)));
end $$;

-- p {type, scope, row_version, note, rows: [{key, label, required, readonly, default, widget}]}
create function public.qaf_structure_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('masterdata.change_masterschemaversion'); c record; r record; v master_schema_version; was jsonb;
begin
  perform need_core();
  select * into c from structure_scope(p);
  perform 1 from core_head for update;
  select * into v from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from (c.g).id and status = 'DRAFT' for update;
  if v.id is null then perform refuse('Không có bản nháp để sửa. Phiên bản đã phát hành không sửa được: hãy tạo phiên bản mới.', 'STALE'); end if;
  perform cfg_open(true, v.row_version, p ->> 'row_version');
  select * into r from structure_rows((c.t).prefix, coalesce(p -> 'rows', '[]'), false);
  perform refuse_fields(r.errs);
  was := structure_facts(v);
  update master_schema_version set fields = r.fields, change_note = norm(p ->> 'note'), contributors = case when contributors @> to_jsonb(me) then contributors else contributors || to_jsonb(me) end, updated_by = me, updated_at = clock_timestamp(), row_version = row_version + 1 where id = v.id returning * into v;
  if structure_facts(v) <> was then perform audit(me, 'UPDATE', 'master_schema', (c.t).prefix || coalesce('/' || (c.g).master_code, ''), was, structure_facts(v)); end if;
  return jsonb_build_object('text', 'Đã lưu bản nháp. Xem trước bên dưới, rồi gửi kiểm tra.');
end $$;

-- p {type, scope, action: new | submit | return | check | release, copy: lay cau truc chung lam ban dau, row_version, reason}
create function public.qaf_structure_action(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('masterdata.view_masterschemaversion'); act text := p ->> 'action'; c record; g master_item; v master_schema_version; o master_schema_version; t record; r record; why text := norm(p ->> 'reason'); scope_ text; f jsonb := '[]'; s text;
begin
  perform need_core();
  perform wants(act is distinct from 'new' or has_perm(me, 'masterdata.add_masterschemaversion'));
  select * into c from structure_scope(p); g := c.g; scope_ := (c.t).prefix || coalesce('/' || g.master_code, '');
  if act = 'new' then
    if g.id is not null and g.status <> 'ACTIVE' then perform refuse('Nhóm không còn được sử dụng hoặc không thuộc loại Master này.'); end if;
    perform 1 from core_head for update;
    if exists (select 1 from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from g.id and status in ('DRAFT', 'REVIEW', 'CHECKED')) then perform refuse('Đã có một phiên bản đang xử lý. Hãy hoàn tất phiên bản đó trước.'); end if;
    select * into o from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from g.id and status = 'EFFECTIVE';
    if o.id is null and coalesce((p ->> 'copy')::boolean, false) then select * into o from master_schema_version where id = structure_for((c.t).prefix, null); end if;
    -- Dong khong con hop voi thu vien duoc giu nguyen; luc gui kiem tra se bao ten.
    for r in select x.x from jsonb_array_elements(coalesce(o.fields, '[]')) with ordinality x(x, n) order by x.n loop select f || case when q.errs = '{}' then q.fields else jsonb_build_array(r.x) end into f from structure_rows((c.t).prefix, jsonb_build_array(r.x), false) q; end loop;
    insert into master_schema_version (type_prefix, group_id, version_no, contributors, fields, created_by, updated_by)
      select (c.t).prefix, g.id, coalesce((select max(version_no) from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from g.id), 0) + 1, jsonb_build_array(me), f, me, me returning * into v;
    perform audit(me, 'CREATE', 'master_schema', scope_, null, structure_facts(v));
    return jsonb_build_object('no', v.version_no, 'text', format('Đã tạo bản nháp V%s. Hãy chọn trường rồi lưu.', v.version_no));
  end if;
  select * into t from (values ('submit', array['DRAFT'], 'REVIEW', array['change_masterschemaversion'], 'Đã gửi kiểm tra.'), ('return', array['REVIEW', 'CHECKED'], 'DRAFT', array['check_schema', 'release_schema', 'change_masterschemaversion'], 'Đã trả về Nháp.'),
    ('check', array['REVIEW'], 'CHECKED', array['check_schema'], 'Đã xác nhận kiểm tra.'), ('release', array['CHECKED'], 'EFFECTIVE', array['release_schema'], 'Đã phê duyệt và phát hành. Đối tượng mới sẽ dùng phiên bản này; đối tượng đã có giữ nguyên dữ liệu.')) z(a, src, dst, perms, say) where z.a = act;
  if not found then perform refuse('Hành động không hợp lệ.'); end if;
  perform wants(exists (select 1 from unnest(t.perms) z(x) where has_perm(me, 'masterdata.' || z.x)));
  perform 1 from core_head for update;
  select * into v from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from g.id and status = any(t.src) for update;
  perform cfg_open(v.id is not null, v.row_version, p ->> 'row_version');
  if act in ('check', 'release') and cfg_self(me, v.created_by, v.contributors) then perform refuse('Bạn đã soạn hoặc sửa phiên bản này nên không được tự kiểm tra/phê duyệt. Cần người khác thực hiện.', 'NOT_ALLOWED'); end if;
  if act <> 'return' then
    if g.id is not null and g.status <> 'ACTIVE' then perform refuse('Nhóm không còn được sử dụng.'); end if;
    select * into r from structure_rows((c.t).prefix, v.fields, true);
    perform refuse_all(array(select r.errs ->> z.k from (select x.x ->> 'key' as k, min(x.n) as n from jsonb_array_elements(v.fields) with ordinality x(x, n) group by 1 union all select '', 100000) z where r.errs ? z.k order by z.n));
    if (select jsonb_agg(x.x -> 'fv' order by x.n) from jsonb_array_elements(r.fields) with ordinality x(x, n)) <> (select jsonb_agg(x.x -> 'fv' order by x.n) from jsonb_array_elements(v.fields) with ordinality x(x, n)) then
      perform refuse('Thư viện trường đã có phiên bản mới hơn cho một số trường. Hãy trả về Nháp, mở Sửa và lưu lại để cập nhật.'); end if;
  end if;
  if act = 'release' then
    for o in select * from master_schema_version where type_prefix = (c.t).prefix and group_id is not distinct from g.id and status = 'EFFECTIVE' for update loop
      update master_schema_version set status = 'SUPERSEDED', row_version = row_version + 1 where id = o.id;
      perform audit(me, 'STATUS', 'master_schema', scope_, jsonb_build_object('version', o.version_no, 'status', 'EFFECTIVE'), jsonb_build_object('version', o.version_no, 'status', 'SUPERSEDED'));
    end loop;
  end if;
  update master_schema_version set status = t.dst, row_version = row_version + 1, checked_by = case act when 'check' then me when 'return' then null else checked_by end, checked_at = case act when 'check' then clock_timestamp() when 'return' then null else checked_at end,
    released_by = case act when 'release' then me else released_by end, released_at = case act when 'release' then clock_timestamp() else released_at end where id = v.id;
  perform audit(me, 'STATUS', 'master_schema', scope_, jsonb_build_object('version', v.version_no, 'status', v.status), jsonb_build_object('version', v.version_no, 'status', t.dst) || case when why is not null then jsonb_build_object('reason', why) else '{}' end);
  return jsonb_build_object('text', t.say);
exception when unique_violation or check_violation then
  get stacked diagnostics s = constraint_name; perform db_refusal(s, sqlerrm); return null;
end $$;

-- Nguoi sua danh muc, soan hoac phat hanh tieu chuan, truong, cau truc, bieu mau cung goi DB02 lay ngay.
create or replace function qaf.edits_core(p_user integer) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select bool_or(has_perm(p_user, x)) from unnest(array['core.manage_accounts', 'masterdata.add_masteritem', 'masterdata.change_masteritem', 'masterdata.add_masterrelation', 'masterdata.change_masterrelation', 'standards.change_standardset', 'standards.change_standardsetversion', 'standards.change_samplingstandardversion', 'standards.approve_standard', 'standards.add_par_uom',
    'fieldlib.change_fieldversion', 'fieldlib.check_field', 'masterdata.change_masterschemaversion', 'masterdata.check_schema', 'formcfg.change_formversion', 'formcfg.release_form']) x $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_fields', 'qaf_field', 'qaf_field_try', 'qaf_field_form', 'qaf_field_save', 'qaf_field_action', 'qaf_structures', 'qaf_structure', 'qaf_structure_try', 'qaf_structure_form', 'qaf_structure_save', 'qaf_structure_action'] loop
    execute format('revoke all on function public.%I(jsonb) from public, anon; grant execute on function public.%I(jsonb) to authenticated;', f, f);
  end loop;
end $$;
