-- D3-04: khai bao danh muc va lien ket nha cung cap, nha san xuat tren Web. Cung quy tac voi ban LOCAL.
-- Chi ghi o DB01; DB02 nhan qua goi dong bo. Khong xoa: danh muc chuyen trang thai, lien ket ket thuc bang ngay.
-- Cau truc truong (master_schema_version) o day chi doc va ap dung; soan va phat hanh cau truc la phan rieng.

create function qaf.master_status_name(s text) returns text language sql immutable set search_path to '' as $$
  select case s when 'DRAFT' then 'Nháp' when 'ACTIVE' then 'Đang dùng' when 'INACTIVE' then 'Tạm ngưng' when 'RETIRED' then 'Ngừng hẳn' else s end $$;

-- ---------------------------------------------------------------- Cau truc truong
-- Nhom co cau truc rieng thi theo cau truc do, khong thi theo cau truc chung cua loai.
create function qaf.structure_for(p_type text, p_group bigint) returns bigint language sql stable set search_path to qaf, pg_temp as $$
  select id from master_schema_version where type_prefix = p_type and status = 'EFFECTIVE' and (group_id = p_group or group_id is null) order by group_id nulls last limit 1 $$;
create function qaf.structure_name(p_id bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select s.type_prefix || coalesce('/' || g.master_code, '') || ' V' || s.version_no from master_schema_version s left join master_item g on g.id = s.group_id where s.id = p_id $$;
create function qaf.structure_fields(p_id bigint) returns table (pos bigint, key text, label text, required boolean, locked boolean, retired boolean, dflt jsonb, data_type text, widget text, decimals integer, options jsonb, rules jsonb, master_type text, unit text, fv bigint)
language sql stable set search_path to qaf, pg_temp as $$
  select r.n, r.x ->> 'key', coalesce(r.x ->> 'label', v.label), (r.x ->> 'required')::boolean, (r.x ->> 'readonly')::boolean or b.status = 'RETIRED', b.status = 'RETIRED', nullif(r.x -> 'default', 'null'),
         b.data_type, r.x ->> 'widget', v.decimals, v.options, v.validation, v.master_type, coalesce(nullif(u.attrs ->> 'symbol', ''), u.name, ''), v.id
    from master_schema_version s cross join lateral jsonb_array_elements(s.fields) with ordinality r(x, n) join field_version v on v.id = (r.x ->> 'fv')::bigint join field_library b on b.id = v.field_id
         left join master_item u on u.id = v.uom_id where s.id = p_id $$;
-- Moi truong tung duoc phat hanh cho loai nay, lan dung moi nhat dung truoc: de loc va de doc lich su.
create function qaf.known_fields(p_type text) returns table (key text, label text, fv bigint, data_type text, options jsonb, master_type text, pos bigint) language sql stable set search_path to qaf, pg_temp as $$
  select z.key, z.label, z.fv, z.data_type, z.options, z.master_type, z.place from (
    select f.key, f.label, f.fv, f.data_type, f.options, f.master_type, row_number() over w as place, row_number() over (partition by f.key order by s.status, s.released_at desc, f.pos) as nth
      from master_schema_version s cross join lateral structure_fields(s.id) f where s.type_prefix = p_type and s.status in ('EFFECTIVE', 'SUPERSEDED') window w as (order by s.status, s.released_at desc, f.pos)) z where z.nth = 1 $$;

create function qaf.system_attrs(p_type text) returns table (pos bigint, key text, label text, options jsonb) language sql stable set search_path to qaf, pg_temp as $$
  select a.n, a.x ->> 'key', a.x ->> 'label', case when jsonb_typeof(a.x -> 'options') = 'array' and jsonb_array_length(a.x -> 'options') > 0 then a.x -> 'options' end
    from master_type t cross join lateral jsonb_array_elements(case when jsonb_typeof(t.attr_schema) = 'array' then t.attr_schema else '[]' end) with ordinality a(x, n) where t.prefix = p_type $$;
create function qaf.option_label(p_options jsonb, p_code text) returns text language sql immutable set search_path to '' as $$
  select coalesce((select x ->> 'label' from jsonb_array_elements(coalesce(p_options, '[]')) x where x ->> 'code' = p_code limit 1), p_code) $$;

-- Gia tri dang luu ma cau truc khong hien. Khong bao gio bo di am tham.
create function qaf.leftovers(p_type text, p_attrs jsonb, p_structure bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'label', coalesce(v.label, k.key), 'text', coalesce(value_text(v.id, k.value), k.value #>> '{}')) order by k.key), '[]')
    from jsonb_each(coalesce(p_attrs, '{}')) k
    left join lateral (select w.id, w.label from field_version w join field_library b on b.id = w.field_id where b.field_key = k.key order by w.status = 'EFFECTIVE' desc, w.version_no limit 1) v on true
   where not exists (select 1 from structure_fields(p_structure) f where f.key = k.key) and not exists (select 1 from system_attrs(p_type) a where a.key = k.key) $$;

-- Thieu gi, sai gi khi xet cac gia tri nay theo cau truc nay.
create function qaf.structure_gaps(p_attrs jsonb, p_structure bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('missing', coalesce(jsonb_agg(f.label order by f.pos) filter (where c.v is null and f.required and not f.retired), '[]'),
    'invalid', coalesce(jsonb_agg(f.label order by f.pos) filter (where c.v is not null and not f.retired and q.error is not null and not keeps_meaning(f.data_type, f.options, f.master_type, c.v)), '[]'))
    from structure_fields(p_structure) f cross join lateral (select nullif(p_attrs -> f.key, 'null') as v) c
    cross join lateral clean_value(f.data_type, f.widget, f.decimals, f.options, f.rules, f.master_type, c.v #>> '{}') q $$;

-- ---------------------------------------------------------------- Danh sach
create function qaf.master_type_of(p_prefix text) returns qaf.master_type language plpgsql stable set search_path to qaf, pg_temp as $$
declare t master_type;
begin
  select * into t from master_type where prefix = upper(p_prefix) and is_enabled;
  if t.prefix is null then perform refuse('Không có loại danh mục này.', 'NOT_FOUND'); end if;
  return t;
end $$;
create function qaf.attrs_text(m qaf.master_item) returns text language sql stable set search_path to qaf, pg_temp as $$
  select string_agg(z.t, '; ' order by z.g, z.n) from (
    select 1 as g, a.pos as n, a.label || ': ' || option_label(a.options, m.attrs ->> a.key) as t from system_attrs(m.type_prefix) a where m.attrs ->> a.key <> ''
    union all select 2, k.pos, k.label || ': ' || value_text(k.fv, m.attrs -> k.key) from known_fields(m.type_prefix) k where nullif(m.attrs -> k.key, 'null') is not null) z $$;
create function qaf.field_has(p_type text, p_options jsonb, p_value text, p_find text) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select case p_type when 'enum' then exists (select 1 from jsonb_array_elements(p_options) o where o ->> 'code' = p_value and (has_plain(o ->> 'label', p_find) or o ->> 'code' = upper(p_find)))
    when 'master_ref' then exists (select 1 from master_item x where x.master_code = p_value and (has_plain(x.name, p_find) or has(x.master_code, p_find)))
    when 'text' then has_plain(p_value, p_find) when 'decimal' then has(p_value, replace(p_find, ',', '.')) else has(p_value, p_find) end $$;

create function public.qaf_master_list(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare
  u integer := need('masterdata.view_masteritem'); t master_type; q text := strip(p ->> 'q'); v_find text := strip(p ->> 'fv'); k record; ids bigint[];
  v_limit integer := least(greatest(coalesce((p ->> 'limit')::integer, 20), 1), 200); v_page integer := greatest(coalesce((p ->> 'page')::integer, 1), 1);
begin
  t := master_type_of(coalesce(strip(p ->> 'type'), (select prefix from master_type where is_enabled order by sort_order, prefix limit 1)));
  select * into k from known_fields(t.prefix) f where f.key = p ->> 'fk';
  select array_agg(m.id order by m.master_code) into ids from master_item m left join master_item g on g.id = m.group_id
   where m.type_prefix = t.prefix
     and (q is null or has(m.master_code, q) or has_plain(m.name, q) or has_plain(m.short_name, q) or has(m.external_code, q))
     and (coalesce(p ->> 'status', '') not in ('DRAFT', 'ACTIVE', 'INACTIVE', 'RETIRED') or m.status = p ->> 'status')
     and (t.group_type is null or coalesce(p ->> 'group', '') = '' or case when p ->> 'group' = 'none' then m.group_id is null else g.master_code = p ->> 'group' end)
     and (k.key is null or v_find is null or field_has(k.data_type, k.options, m.attrs ->> k.key, v_find))
     and (p ->> 'need' is distinct from '1' or m.status <> 'RETIRED' and structure_for(t.prefix, m.group_id) is distinct from coalesce(m.schema_version_id, 0) and structure_for(t.prefix, m.group_id) is not null);
  return jsonb_build_object('type', t.prefix, 'name', t.name, 'group_name', (select name from master_type where prefix = t.group_type), 'total', coalesce(cardinality(ids), 0), 'page', v_page, 'limit', v_limit,
    'types', (select jsonb_agg(jsonb_build_object('type', x.prefix, 'name', x.name) order by x.sort_order, x.prefix) from master_type x where x.is_enabled),
    'groups', (select coalesce(jsonb_agg(jsonb_build_array(g.master_code, g.name) order by g.master_code), '[]') from master_item g where g.type_prefix = t.group_type),
    'ungrouped', t.group_type is not null and exists (select 1 from master_item m where m.type_prefix = t.prefix and m.group_id is null),
    'fields', (select coalesce(jsonb_agg(jsonb_build_array(f.key, f.label) order by f.pos), '[]') from known_fields(t.prefix) f),
    'structured', exists (select 1 from master_schema_version s where s.type_prefix = t.prefix and s.status = 'EFFECTIVE'),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('code', m.master_code, 'name', m.name, 'group', g.name, 'short', m.short_name, 'external', m.external_code, 'attrs', attrs_text(m), 'status', m.status, 'status_name', master_status_name(m.status),
        'behind', case when m.status <> 'RETIRED' and c.cur is distinct from m.schema_version_id then structure_name(c.cur) end) order by m.master_code), '[]')
      from master_item m left join master_item g on g.id = m.group_id cross join lateral (select structure_for(t.prefix, m.group_id) as cur) c where m.id = any(ids[(v_page - 1) * v_limit + 1 : v_page * v_limit])));
end $$;

-- ---------------------------------------------------------------- Lien ket
create function qaf.link_words(r qaf.master_relation) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', r.id, 'role', case when r.relation_type like '%\_SUPPLIER' then 'Nhà cung cấp' else 'Nhà sản xuất' end, 'item', f.master_code, 'item_name', f.name, 'org', o.master_code, 'org_name', o.name,
    'from', r.valid_from, 'to', r.valid_to, 'note', r.note, 'open', r.valid_to is null or r.valid_to >= today(),
    'state', case when r.valid_to < today() then 'Đã kết thúc' when r.valid_from > today() then 'Chưa tới ngày' else 'Đang hiệu lực' end)
    from master_item f, master_item o where f.id = r.from_item_id and o.id = r.to_item_id $$;
create function qaf.org_can(m qaf.master_item, p_side text) returns boolean language sql immutable set search_path to '' as $$ select m.type_prefix = 'ORG' and m.status = 'ACTIVE' and coalesce(m.attrs ->> 'org_role' in (p_side, 'BOTH'), false) $$;
create function qaf.link_orgs() returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_object_agg(s.side, (select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.name) order by m.master_code), '[]') from master_item m where org_can(m, s.side))) from (values ('SUPPLIER'), ('MANUFACTURER')) s(side) $$;

create function public.qaf_links(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare
  u integer := need('masterdata.view_masterrelation'); q text := strip(p ->> 'q'); ids bigint[];
  v_kind text := case when p ->> 'kind' in ('PKG', 'MAT') then p ->> 'kind' end; v_limit integer := least(greatest(coalesce((p ->> 'limit')::integer, 20), 1), 200); v_page integer := greatest(coalesce((p ->> 'page')::integer, 1), 1);
begin
  select array_agg(m.id order by m.type_prefix desc, m.master_code) into ids from master_item m where m.type_prefix in ('PKG', 'MAT') and m.type_prefix = coalesce(v_kind, m.type_prefix)
     and (q is null or has_plain(m.name, q) or has(m.master_code, q) or exists (select 1 from master_relation r join master_item o on o.id = r.to_item_id where r.from_item_id = m.id and (has_plain(o.name, q) or has(o.master_code, q))));
  return jsonb_build_object('total', coalesce(cardinality(ids), 0), 'page', v_page, 'limit', v_limit, 'orgs', link_orgs(),
    'items', (select coalesce(jsonb_agg(jsonb_build_array(m.master_code, m.name) order by m.type_prefix desc, m.master_code), '[]') from master_item m where m.type_prefix in ('PKG', 'MAT') and m.type_prefix = coalesce(v_kind, m.type_prefix) and m.status = 'ACTIVE'),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('code', m.master_code, 'name', m.name, 'status', m.status, 'status_name', master_status_name(m.status),
        'links', (select coalesce(jsonb_agg(link_words(r) order by r.relation_type, r.valid_from desc, r.id), '[]') from master_relation r where r.from_item_id = m.id)) order by m.type_prefix desc, m.master_code), '[]')
      from master_item m where m.id = any(ids[(v_page - 1) * v_limit + 1 : v_page * v_limit])));
end $$;

-- p: {item, org, side: SUPPLIER | MANUFACTURER, from, note}
create function public.qaf_link_add(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('masterdata.add_masterrelation'); m master_item; o master_item; v_side text := p ->> 'side'; v_type text; v_from date; d record; r master_relation;
begin
  perform need_core();
  perform 1 from core_head for update;
  if v_side is null or v_side not in ('SUPPLIER', 'MANUFACTURER') then perform refuse('Hãy chọn vai trò nhà cung cấp hoặc nhà sản xuất.'); end if;
  select * into m from master_item where master_code = p ->> 'item' and type_prefix in ('PKG', 'MAT') and status = 'ACTIVE';
  select * into o from master_item where master_code = p ->> 'org' and type_prefix = 'ORG' and status = 'ACTIVE';
  if m.id is null then perform refuse('Hãy chọn bao bì hoặc nguyên liệu đang dùng.'); end if;
  if o.id is null then perform refuse('Hãy chọn nhà cung cấp hoặc nhà sản xuất đang dùng.'); end if;
  if not org_can(o, v_side) then perform refuse(format('%s không có vai trò %s.', o.master_code, case v_side when 'SUPPLIER' then 'Nhà cung cấp' else 'Nhà sản xuất' end)); end if;
  select * into d from parse_day(p ->> 'from');
  if d.error is not null then perform refuse('Từ ngày: ' || d.error || '.'); end if;
  v_from := coalesce(d.d, today()); v_type := m.type_prefix || '_' || v_side;
  if exists (select 1 from master_relation x where x.from_item_id = m.id and x.to_item_id = o.id and x.relation_type = v_type and (x.valid_to is null or x.valid_to >= greatest(v_from, today()))) then
    perform refuse('Liên kết này đang còn hiệu lực, không tạo trùng.'); end if;
  if exists (select 1 from master_relation x where x.from_item_id = m.id and x.to_item_id = o.id and x.relation_type = v_type and x.valid_from = v_from) then
    perform refuse('Đã có liên kết bắt đầu đúng ngày này. Hãy chọn ngày khác.'); end if;
  insert into master_relation (from_item_id, to_item_id, relation_type, valid_from, note, created_by) values (m.id, o.id, v_type, v_from, strip(p ->> 'note'), me) returning * into r;
  perform audit(me, 'CREATE', 'master_relation', m.master_code || '->' || o.master_code, null, jsonb_build_object('type', v_type, 'valid_from', v_from));
  return link_words(r);
end $$;

create function public.qaf_link_end(p_id bigint, p_day text default null) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('masterdata.change_masterrelation'); r master_relation; d record; v_end date; w jsonb;
begin
  perform need_core();
  perform 1 from core_head for update;
  select * into r from master_relation where id = p_id for update;
  if r.id is null then perform refuse('Không tìm thấy liên kết này.', 'NOT_FOUND'); end if;
  if r.valid_to < today() then perform refuse('Liên kết này đã kết thúc. Muốn dùng lại, hãy thêm liên kết mới.'); end if;
  select * into d from parse_day(p_day);
  v_end := coalesce(d.d, today());
  if d.error is not null then perform refuse('Ngày kết thúc: ' || d.error || '.'); end if;
  if v_end < r.valid_from then perform refuse(format('Ngày kết thúc không được trước ngày bắt đầu %s.', dmy(r.valid_from))); end if;
  w := link_words(r);
  update master_relation set valid_to = v_end where id = r.id returning * into r;
  perform audit(me, 'UPDATE', 'master_relation', (w ->> 'item') || '->' || (w ->> 'org'), jsonb_build_object('valid_to', w -> 'to'), jsonb_build_object('valid_to', r.valid_to));
  return link_words(r);
end $$;

-- ---------------------------------------------------------------- Mot danh muc
create function qaf.master_snapshot(m qaf.master_item) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('name', m.name, 'short_name', m.short_name, 'external_code', m.external_code, 'status', m.status, 'valid_from', m.valid_from, 'valid_to', m.valid_to, 'note', m.note, 'master_code', m.master_code, 'attrs', m.attrs, 'row_version', m.row_version)
    || case when t.group_type is not null then jsonb_build_object('group', (select g.master_code from master_item g where g.id = m.group_id)) else '{}' end
    || case when m.schema_version_id is not null then jsonb_build_object('schema', structure_name(m.schema_version_id)) else '{}' end from master_type t where t.prefix = m.type_prefix $$;
-- [[ten, cu, moi]] bang chu
create function qaf.master_changes(p_type text, a jsonb, b jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  with s as (select x.pos, x.label, a ->> x.key as o, b ->> x.key as n, x.key from (values (1, 'name', 'Tên'), (2, 'short_name', 'Tên viết tắt'), (3, 'external_code', 'Mã tham chiếu ngoài'), (4, 'status', 'Trạng thái'), (5, 'valid_from', 'Hiệu lực từ'), (6, 'valid_to', 'Hiệu lực đến'), (7, 'note', 'Ghi chú'), (8, 'group', 'Nhóm'), (9, 'schema', 'Cấu trúc áp dụng')) x(pos, key, label)),
  e as (select k.key, nullif(a -> 'attrs' -> k.key, 'null') as o, nullif(b -> 'attrs' -> k.key, 'null') as n from (select jsonb_object_keys(coalesce(nullif(a -> 'attrs', 'null'), '{}') || coalesce(nullif(b -> 'attrs', 'null'), '{}')) as key) k),
  w as (select 100 + coalesce(y.pos, f.pos + 100, 1000) as pos, coalesce(y.label, f.label, e.key) as label,
          case when y.key is not null then option_label(y.options, e.o #>> '{}') when f.key is not null then value_text(f.fv, e.o) else e.o #>> '{}' end as o,
          case when y.key is not null then option_label(y.options, e.n #>> '{}') when f.key is not null then value_text(f.fv, e.n) else e.n #>> '{}' end as n
          from e left join system_attrs(p_type) y on y.key = e.key left join known_fields(p_type) f on f.key = e.key and y.key is null where e.o is distinct from e.n)
  select coalesce(jsonb_agg(jsonb_build_array(z.label, z.o, z.n) order by z.pos, z.label), '[]') from (
    select pos, label, case key when 'status' then master_status_name(o) else regexp_replace(o, '^(\d{4})-(\d\d)-(\d\d)$', '\3/\2/\1') end as o, case key when 'status' then master_status_name(n) else regexp_replace(n, '^(\d{4})-(\d\d)-(\d\d)$', '\3/\2/\1') end as n from s where o is distinct from n
    union all select pos, label, o, n from w) z $$;

create function public.qaf_master_item(p_code text) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('masterdata.view_masteritem'); m master_item; t master_type; v_cur bigint; v_links boolean := has_perm(u, 'masterdata.view_masterrelation');
begin
  select * into m from master_item where master_code = p_code;
  if m.id is null then perform refuse('Không tìm thấy danh mục này.', 'NOT_FOUND'); end if;
  t := master_type_of(m.type_prefix);
  v_cur := case when m.status <> 'RETIRED' then structure_for(m.type_prefix, m.group_id) end;
  if v_cur = m.schema_version_id then v_cur := null; end if;
  return jsonb_build_object('code', m.master_code, 'type', t.prefix, 'type_name', t.name, 'name', m.name, 'short', m.short_name, 'external', m.external_code, 'status', m.status, 'status_name', master_status_name(m.status), 'from', m.valid_from, 'to', m.valid_to, 'note', m.note,
      'group', (select jsonb_build_array(g.master_code, g.name) from master_item g where g.id = m.group_id),
      'attrs', (select coalesce(jsonb_agg(jsonb_build_array(a.label, option_label(a.options, m.attrs ->> a.key)) order by a.pos), '[]') from system_attrs(t.prefix) a),
      'fields', (select coalesce(jsonb_agg(jsonb_build_object('label', f.label, 'text', value_text(f.fv, m.attrs -> f.key), 'retired', f.retired) order by f.pos), '[]') from structure_fields(m.schema_version_id) f),
      'structure', structure_name(m.schema_version_id), 'left', leftovers(t.prefix, m.attrs, m.schema_version_id),
      'newer', case when v_cur is not null then structure_gaps(m.attrs, v_cur) || jsonb_build_object('name', structure_name(v_cur)) end,
      'created', (select jsonb_build_array(a.username, m.created_at) from auth_user a where a.id = m.created_by), 'updated', (select jsonb_build_array(a.username, m.updated_at) from auth_user a where a.id = m.updated_by))
    || jsonb_build_object(
      'links', case when v_links and t.prefix in ('PKG', 'MAT') then (select coalesce(jsonb_agg(link_words(r) order by r.relation_type, r.valid_from desc, r.id), '[]') from master_relation r where r.from_item_id = m.id) end,
      'orgs', case when v_links and t.prefix in ('PKG', 'MAT') then link_orgs() end,
      'linked_to', case when v_links and t.prefix = 'ORG' then (select coalesce(jsonb_agg(z.j order by z.n), '[]') from (select link_words(r) as j, row_number() over (order by f.master_code, r.relation_type, r.valid_from desc, r.id) as n from master_relation r join master_item f on f.id = r.from_item_id where r.to_item_id = m.id limit 200) z) end,
      'member_types', (select jsonb_agg(jsonb_build_array(x.prefix, x.name) order by x.sort_order) from master_type x where x.group_type = t.prefix and x.is_enabled),
      'members', (select jsonb_build_object('n', count(*), 'rows', coalesce(jsonb_agg(jsonb_build_array(z.master_code, z.name) order by z.master_code) filter (where z.n <= 50), '[]')) from (select x.master_code, x.name, row_number() over (order by x.master_code) as n from master_item x where x.group_id = m.id) z),
      'history', (select coalesce(jsonb_agg(jsonb_build_object('at', h.at, 'user', h.username, 'new', h.before is null, 'what', case h.action when 'CREATE' then 'Tạo' when 'UPDATE' then 'Sửa' else h.action end, 'changes', master_changes(t.prefix, h.before, h.after)) order by h.at desc, h.id desc), '[]')
          from (select * from audit_log where entity = 'master_item' and entity_id = m.master_code order by at desc, id desc limit 100) h));
end $$;

-- ---------------------------------------------------------------- Man hinh nhap
-- Nhom dang chon: ma nhom gui len; khong gui thi giu nhom dang luu.
create function qaf.chosen_group(t qaf.master_type, o qaf.master_item, p jsonb, out g bigint, out error text) language plpgsql stable set search_path to qaf, pg_temp as $$
declare v text := strip(p ->> 'group');
begin
  if t.group_type is null then return; end if;
  if not p ? 'group' and o.id is not null then g := o.group_id; return; end if;
  if v is null then
    if t.group_required and (o.id is null or o.group_id is not null) then error := 'Hãy chọn nhóm.'; end if;
    return;
  end if;
  select x.id into g from master_item x where x.master_code = v and x.type_prefix = t.group_type and (x.status = 'ACTIVE' or x.id = o.group_id);
  if g is null then error := 'Nhóm không tồn tại hoặc không còn được sử dụng.'; end if;
end $$;
create function qaf.field_choices(p_type text, p_options jsonb, p_master text, p_now jsonb, p_fv bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select case when p_type = 'pass_fail' then '[["PASS", "Đạt"], ["FAIL", "Không đạt"]]'::jsonb when p_type in ('enum', 'master_ref') then c.j || case when p_now is null or exists (select 1 from jsonb_array_elements(c.j) x where x -> 0 = p_now) then '[]' else jsonb_build_array(jsonb_build_array(p_now, value_text(p_fv, p_now) || ' (ngừng dùng)')) end end
    from (select case p_type when 'enum' then (select jsonb_agg(jsonb_build_array(o ->> 'code', o ->> 'label') order by n) from jsonb_array_elements(p_options) with ordinality w(o, n) where coalesce((o ->> 'active')::boolean, true))
      when 'master_ref' then (select jsonb_agg(jsonb_build_array(z.master_code, z.master_code || ' — ' || z.name) order by z.master_code) from (select m.master_code, m.name from master_item m where m.type_prefix = p_master and m.status = 'ACTIVE' order by m.master_code limit 500) z) end as k) q
    cross join lateral (select coalesce(q.k, '[]') as j) c $$;

-- p: {type} them moi; {code} sua; kem {group} khi doi nhom, {apply: true} khi ap dung cau truc moi. Chi doc, chua luu gi.
create function public.qaf_master_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer; t master_type; m master_item; g bigint; e text; v_target bigint; v_newer bigint; v_moved boolean; v_new boolean := strip(p ->> 'code') is null;
begin
  u := need(case when v_new then 'masterdata.add_masteritem' else 'masterdata.change_masteritem' end);
  if v_new then t := master_type_of(p ->> 'type');
  else
    select * into m from master_item where master_code = p ->> 'code';
    if m.id is null then perform refuse('Không tìm thấy danh mục này.', 'NOT_FOUND'); end if;
    t := master_type_of(m.type_prefix);
  end if;
  select * into g, e from chosen_group(t, m, p);
  v_moved := not v_new and g is distinct from m.group_id;
  v_target := case when v_new or v_moved or (p ->> 'apply')::boolean then structure_for(t.prefix, g) else m.schema_version_id end;
  v_newer := case when not v_new and not v_moved and not coalesce((p ->> 'apply')::boolean, false) then structure_for(t.prefix, m.group_id) end;
  if v_newer = m.schema_version_id then v_newer := null; end if;
  return jsonb_build_object('type', t.prefix, 'type_name', t.name, 'code', m.master_code, 'name', m.name, 'short_name', m.short_name, 'external_code', m.external_code, 'status', coalesce(m.status, 'ACTIVE'), 'valid_from', m.valid_from, 'valid_to', m.valid_to, 'note', m.note, 'row_version', m.row_version,
    'group', (select x.master_code from master_item x where x.id = g), 'group_name', (select x.name from master_type x where x.prefix = t.group_type), 'group_required', t.group_required and (v_new or m.group_id is not null), 'group_missing', t.group_required and not v_new and m.group_id is null,
    'groups', case when t.group_type is not null then (select coalesce(jsonb_agg(jsonb_build_array(x.master_code, x.master_code || ' — ' || x.name) order by x.master_code), '[]') from master_item x where x.type_prefix = t.group_type and (x.status = 'ACTIVE' or x.id = m.group_id)) end,
    'attrs', (select coalesce(jsonb_agg(jsonb_build_object('key', a.key, 'label', a.label, 'value', m.attrs ->> a.key, 'options', (select jsonb_agg(jsonb_build_array(o ->> 'code', o ->> 'label') order by n) from jsonb_array_elements(a.options) with ordinality w(o, n))) order by a.pos), '[]') from system_attrs(t.prefix) a),
    'schema', v_target, 'structure', structure_name(v_target), 'apply', coalesce((p ->> 'apply')::boolean, false),
    'fields', (select coalesce(jsonb_agg(jsonb_build_object('key', f.key, 'label', f.label, 'unit', f.unit, 'type', f.data_type, 'widget', f.widget, 'required', f.required, 'locked', f.locked, 'retired', f.retired,
          'value', z.v, 'text', value_text(f.fv, z.v), 'options', field_choices(f.data_type, f.options, f.master_type, z.v, f.fv),
          'hint', case when f.retired then 'Trường đã ngừng dùng: chỉ xem giá trị cũ.' when f.locked and c.v is null then case when v_new then 'Chỉ đọc, theo cấu trúc.' else 'Chỉ đọc. Khi lưu sẽ nhận giá trị mặc định này.' end
                       when not v_new and c.v is null and f.dflt is not null then format('Giá trị mặc định của cấu trúc: %s. Hệ thống không tự điền vào hồ sơ đã có.', value_text(f.fv, f.dflt)) end) order by f.pos), '[]')
        from structure_fields(v_target) f cross join lateral (select nullif(m.attrs -> f.key, 'null') as v) c cross join lateral (select case when c.v is null and not f.retired and (v_new or f.locked) then f.dflt else c.v end as v) z),
    'left', case when v_new then '[]' else leftovers(t.prefix, m.attrs, v_target) end, 'ask_keep', v_moved or (not v_new and v_target is not null and v_target is distinct from m.schema_version_id),
    'newer', case when v_newer is not null then structure_gaps(m.attrs, v_newer) || jsonb_build_object('name', structure_name(v_newer)) end);
end $$;

-- Tra ve {truong: loi} trong details khi co o nhap sai (ma FIELDS); REDRAW khi cau truc ap dung khac cau truc nguoi dung dang thay.
create function public.qaf_master_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare
  me integer; t master_type; o master_item; n master_item; g bigint; e text; v_new boolean := strip(p ->> 'code') is null; v_target bigint; v_moved boolean; v_same boolean; errs jsonb := '{}'; a record; f record; c record; d record; cur jsonb; x text; v jsonb; before jsonb; v_dup text; v_no integer;
begin
  me := need(case when v_new then 'masterdata.add_masteritem' else 'masterdata.change_masteritem' end);
  perform need_core();
  perform 1 from core_head for update;                    -- lan luot: hai nguoi luu cung luc khong tao hai muc trung ten
  if v_new then t := master_type_of(p ->> 'type'); n.attrs := '{}';
  else
    select * into o from master_item where master_code = p ->> 'code' for update;
    if o.id is null then perform refuse('Không tìm thấy danh mục này.', 'NOT_FOUND'); end if;
    t := master_type_of(o.type_prefix); n := o; before := master_snapshot(o);
    if (p ->> 'row_version')::integer is distinct from o.row_version then perform refuse('Bản ghi đã được người khác thay đổi sau khi bạn mở. Hãy tải lại trang rồi sửa lại.', 'CHANGED'); end if;
  end if;
  select * into g, e from chosen_group(t, o, p);
  if e is not null then perform refuse(e, 'FIELDS', jsonb_build_object('group', e)); end if;
  v_moved := not v_new and g is distinct from o.group_id;
  v_target := case when v_new or v_moved or (p ->> 'apply')::boolean then structure_for(t.prefix, g) else o.schema_version_id end;
  v_same := not v_new and v_target = o.schema_version_id;
  if (nullif(p ->> 'schema', ''))::bigint is distinct from v_target then perform refuse('Cấu trúc trường áp dụng vừa thay đổi. Chưa lưu: hãy kiểm tra lại các trường rồi bấm Lưu.', 'REDRAW'); end if;

  n.name := squash(normalize(p ->> 'name', NFC)); n.short_name := strip(p ->> 'short_name'); n.external_code := strip(p ->> 'external_code'); n.note := strip(p ->> 'note'); n.status := p ->> 'status';
  if n.name is null then errs := errs || '{"name": "Tên không được để trống."}'; elsif length(n.name) > 300 then errs := errs || '{"name": "Tên: tối đa 300 ký tự."}'; end if;
  if length(n.short_name) > 100 then errs := errs || '{"short_name": "Tối đa 100 ký tự."}'; end if;
  if length(n.external_code) > 100 then errs := errs || '{"external_code": "Tối đa 100 ký tự."}'; end if;
  if n.status is null or n.status not in ('DRAFT', 'ACTIVE', 'INACTIVE', 'RETIRED') then errs := errs || '{"status": "Hãy chọn trạng thái."}'; end if;
  select * into d from parse_day(p ->> 'valid_from'); n.valid_from := d.d; if d.error is not null then errs := errs || jsonb_build_object('valid_from', 'Ngày không hợp lệ, hãy nhập dd/mm/yyyy.'); end if;
  select * into d from parse_day(p ->> 'valid_to'); n.valid_to := d.d; if d.error is not null then errs := errs || jsonb_build_object('valid_to', 'Ngày không hợp lệ, hãy nhập dd/mm/yyyy.'); end if;
  if n.valid_to < n.valid_from then errs := errs || '{"valid_to": "Ngày hết hiệu lực phải sau hoặc bằng ngày bắt đầu."}'; end if;
  if not errs ? 'name' and not errs ? 'status' and n.status <> 'RETIRED' then
    select m.master_code into v_dup from master_item m where m.type_prefix = t.prefix and m.status <> 'RETIRED' and m.id is distinct from o.id and fold(m.name) = fold(n.name) order by m.master_code limit 1;
    if v_dup is not null then errs := errs || jsonb_build_object('name', format('Đã có %s cùng tên (%s).', t.prefix, v_dup)); end if;
  end if;

  for a in select * from system_attrs(t.prefix) loop
    continue when not coalesce(p -> 'attrs', '{}') ? a.key;
    x := strip(p -> 'attrs' ->> a.key);
    if x is null then n.attrs := n.attrs - a.key;
    elsif a.options is not null and not exists (select 1 from jsonb_array_elements(a.options) w where w ->> 'code' = x) then errs := errs || jsonb_build_object('attr_' || a.key, 'Lựa chọn không có trong danh sách.');
    elsif length(x) > 200 then errs := errs || jsonb_build_object('attr_' || a.key, 'Tối đa 200 ký tự.');
    else n.attrs := n.attrs || jsonb_build_object(a.key, x); end if;
  end loop;

  for f in select * from structure_fields(v_target) order by pos loop
    cur := nullif(o.attrs -> f.key, 'null');
    if f.locked then v := case when cur is not null or f.retired then cur else f.dflt end;
    else
      x := strip(p -> 'values' ->> f.key);
      select * into c from clean_value(f.data_type, f.widget, f.decimals, f.options, f.rules, f.master_type, x);
      v := c.val; e := c.error;
      if e is not null and x = cur #>> '{}' and (v_same or keeps_meaning(f.data_type, f.options, f.master_type, cur)) then v := cur; e := null; end if;   -- gia tri da luu, khong ai go lai
      if e is null and v is null and f.required then e := 'Bắt buộc nhập.'; end if;
      if e is not null then errs := errs || jsonb_build_object('x_' || f.key, e); end if;
    end if;
    n.attrs := case when v is null then n.attrs - f.key else n.attrs || jsonb_build_object(f.key, v) end;
  end loop;
  if (v_moved or not v_new and v_target is not null and not coalesce(v_same, false)) and leftovers(t.prefix, o.attrs, v_target) <> '[]' and not coalesce((p ->> 'keep')::boolean, false) then
    errs := errs || '{"keep": "Có giá trị không thuộc cấu trúc áp dụng. Hãy đánh dấu xác nhận giữ lại các giá trị đó làm dữ liệu cũ."}'; end if;
  if errs <> '{}' then perform refuse('Chưa lưu: còn ' || (select count(*) from jsonb_object_keys(errs)) || ' ô cần sửa.', 'FIELDS', errs); end if;

  if v_new then
    insert into master_counter (type_prefix) values (t.prefix) on conflict do nothing;
    update master_counter set last_no = last_no + 1 where type_prefix = t.prefix returning last_no into v_no;
    insert into master_item (master_code, type_prefix, name, short_name, external_code, status, valid_from, valid_to, note, attrs, group_id, schema_version_id, created_by, updated_by)
      values (t.prefix || '-' || lpad(v_no::text, 6, '0'), t.prefix, n.name, n.short_name, n.external_code, n.status, n.valid_from, n.valid_to, n.note, n.attrs, g, v_target, me, me) returning * into n;
  else
    update master_item set name = n.name, short_name = n.short_name, external_code = n.external_code, status = n.status, valid_from = n.valid_from, valid_to = n.valid_to, note = n.note, attrs = n.attrs, group_id = g, schema_version_id = v_target,
      updated_by = me, updated_at = clock_timestamp(), row_version = o.row_version + 1 where id = o.id returning * into n;
  end if;
  perform audit(me, case when v_new then 'CREATE' else 'UPDATE' end, 'master_item', n.master_code, before, master_snapshot(n));
  return jsonb_build_object('code', n.master_code, 'name', n.name, 'type', n.type_prefix);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_master_list(jsonb)', 'qaf_master_item(text)', 'qaf_master_form(jsonb)', 'qaf_master_save(jsonb)', 'qaf_links(jsonb)', 'qaf_link_add(jsonb)', 'qaf_link_end(bigint, text)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
