-- D3-08: du lieu cho tep Excel tong hop mot sheet (Long Format) va tep danh sach phieu. Trang Web hoi ca hai Database roi tu ghi mot tep; khong luu tep o may chu.
-- Thu tu: begin (kiem quyen, dem, ghi nhat ky, tra danh sach phieu kem so dong va dau noi dung) -> rows (doc tung nhom phieu) -> end (ghi nhat ky ket qua).
-- So dong duoc dem rieng, khong lay tu cac dong da doc, de trang Web doi chieu truoc khi dua tep.

-- ---------------------------------------------------------------- Pham vi
create function qaf.ds_uses(u integer) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array[data_use_now()] || case when data_use_now() = 'OFFICIAL' and has_perm(u, 'iqc.view_uat_records') then array['UAT'] else '{}' end $$;
create function qaf.use_name(s text) returns text language sql immutable set search_path to '' as $$ select case s when 'TEST' then 'Thử nghiệm' when 'UAT' then 'UAT' when 'OFFICIAL' then 'Chính thức' else s end $$;

create function qaf.ds_need() returns integer language plpgsql stable set search_path to qaf, pg_temp as $$
begin perform need('iqc.view_iqcrecord'); return need('iqc.export_dataset'); end $$;

-- Ban hien hanh cua moi phieu: ban da phe duyet, hoac ban moi nhat neu chua ban nao duoc phe duyet.
create function qaf.ds_current(p_ids bigint[]) returns bigint[] language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(array_agg(x.id), '{}') from (select distinct on (r.record_uid) r.id from iqc_record r where r.record_uid in (select o.record_uid from iqc_record o where o.id = any(p_ids)) order by r.record_uid, r.status <> 'APPROVED', r.revision_no desc) x where x.id = any(p_ids) $$;

-- Mot o loc khong doc duoc la loi: khong am tham mo rong hay thu hep du lieu. words: [[ten dieu kien, noi dung], ...]. other, cancelled: so phieu cung khop nhung khong xuat.
create function qaf.ds_scope(u integer, p jsonb, out ids bigint[], out cur bigint[], out words jsonb, out v_use text, out v_all boolean, out other integer, out cancelled integer) language plpgsql stable set search_path to qaf, pg_temp as $$
declare e text[] := '{}'; w jsonb := '[]'; a record; b record; k text := coalesce(strip(p ->> 'date_kind'), 'received'); k_name text; f text := strip(p ->> 'form'); m text := strip(p ->> 'module'); st text := strip(p ->> 'status'); con text := strip(p ->> 'conclusion');
  al text := strip(p ->> 'auto_lot'); ml text := strip(p ->> 'mfr_lot'); v_lot text := strip(p ->> 'lot'); q text := strip(p ->> 'q'); rv text := coalesce(strip(p ->> 'rev'), 'current'); mine boolean := coalesce(p ->> 'mine', '') in ('1', 'true'); x record; t text; i master_item; v bigint[] := '{}'; found_ bigint[];
begin
  v_use := coalesce(strip(p ->> 'use'), data_use_now());
  if v_use = any(ds_uses(u)) then w := w || jsonb_build_array(jsonb_build_array('Loại hồ sơ', use_name(v_use))); else e := e || 'Bạn không có quyền xem loại hồ sơ này.'::text; end if;
  k_name := case k when 'received' then 'Ngày nhận' when 'inspection' then 'Ngày kiểm tra' when 'created' then 'Ngày tạo' when 'production' then 'Ngày sản xuất' end;
  if k_name is null then e := e || 'Loại ngày không hợp lệ.'::text; end if;
  select * into a from parse_day(p ->> 'from'); select * into b from parse_day(p ->> 'to');
  if a.error is not null then e := e || ('Từ ngày: ' || a.error || '.'); end if;
  if b.error is not null then e := e || ('Đến ngày: ' || b.error || '.'); end if;
  if a.d > b.d then e := e || format('Khoảng ngày không đúng: %s – %s.', dmy(a.d), dmy(b.d)); end if;
  if num_nonnulls(a.d, b.d) > 0 then w := w || jsonb_build_array(jsonb_build_array(k_name, case when b.d is null then 'từ ' || dmy(a.d) when a.d is null then 'đến ' || dmy(b.d) else dmy(a.d) || ' – ' || dmy(b.d) end)); end if;
  for x in select * from (values (1, 'factory', 'Nhà máy'), (2, 'object', 'Đối tượng'), (3, 'supplier', 'Nhà cung cấp'), (4, 'manufacturer', 'Nhà sản xuất'), (5, 'group', 'Nhóm đối tượng')) z(n, key, name) order by n loop
    t := strip(p ->> x.key); v[x.n] := null; i := null;
    if t is null then continue; end if;
    if t ~ '^[0-9]{1,15}$' then select * into i from master_item where id = t::bigint; end if;
    if i.id is null then e := e || (x.name || ' không có trong Master Data.'); else v[x.n] := i.id; w := w || jsonb_build_array(jsonb_build_array(x.name, i.master_code || ' — ' || i.name)); end if;
  end loop;
  if m is not null then if exists (select 1 from form where module_code = m) then w := w || jsonb_build_array(jsonb_build_array('Module', m)); else e := e || 'Module không có trong hệ thống.'::text; end if; end if;
  if f is not null then if exists (select 1 from form where form_code = f) then w := w || jsonb_build_array(jsonb_build_array('Biểu mẫu', f)); else e := e || 'Biểu mẫu không có trong hệ thống.'::text; end if; end if;
  if al is not null then if al ~ '^[0-9]{6}$' then w := w || jsonb_build_array(jsonb_build_array('Số lô tự động', al)); else e := e || 'Số lô tự động: nhập đủ 6 chữ số, ví dụ 120526.'::text; end if; end if;
  if ml is not null then w := w || jsonb_build_array(jsonb_build_array('Số lô nhà sản xuất có chứa', ml)); end if;
  if con is not null then
    t := case con when 'NONE' then 'Chưa có kết luận' else conclusion_name(con) end;
    if t is null then e := e || 'Kết luận không hợp lệ.'::text; else w := w || jsonb_build_array(jsonb_build_array('Kết luận', t)); end if;
  end if;
  if st is null or st = 'ALL' or st in ('DRAFT', 'SUBMITTED', 'CHECKED', 'RETURNED', 'APPROVED', 'REOPENED', 'SUPERSEDED', 'CANCELLED') then
    w := w || jsonb_build_array(jsonb_build_array('Trạng thái', case when st is null then 'Tất cả, trừ phiếu hủy' when st = 'ALL' then 'Tất cả, gồm phiếu hủy' else status_name(st) end));
  else e := e || 'Trạng thái không hợp lệ.'::text; end if;
  if rv not in ('current', 'all') then e := e || 'Phạm vi phiên bản không hợp lệ.'::text; end if;
  v_all := rv = 'all';
  if v_all and not has_perm(u, 'iqc.export_dataset_history') then e := e || 'Bạn không có quyền xuất mọi phiên bản phiếu.'::text; end if;
  w := w || jsonb_build_array(jsonb_build_array('Phiên bản phiếu', case when v_all then 'Tất cả phiên bản' else 'Phiên bản hiện hành của mỗi phiếu' end));
  if v_lot is not null then w := w || jsonb_build_array(jsonb_build_array('Số lô (tự động hoặc nhà sản xuất)', v_lot)); end if;
  if q is not null then w := w || jsonb_build_array(jsonb_build_array('Tìm nhanh', q)); end if;
  if mine then w := w || jsonb_build_array(jsonb_build_array('Chỉ việc của tôi', 'Có')); end if;
  perform refuse_all(e);
  words := w;
  found_ := array(select r.id from iqc_record r where r.data_use = v_use
    and (num_nonnulls(a.d, b.d) = 0 or case k when 'production' then exists (select 1 from iqc_record_lot l where l.record_id = r.id and (a.d is null or l.production_date >= a.d) and (b.d is null or l.production_date <= b.d))
            or r.lot_schema is null and r.production_date is not null and (a.d is null or r.production_date >= a.d) and (b.d is null or r.production_date <= b.d)
          else case k when 'received' then r.received_date when 'inspection' then r.inspection_date else (r.created_at at time zone 'Asia/Ho_Chi_Minh')::date end between coalesce(a.d, '-infinity') and coalesce(b.d, 'infinity') end)
    and (v[1] is null or r.factory_id = v[1]) and (v[2] is null or r.package_id = v[2]) and (v[3] is null or r.supplier_org_id = v[3]) and (v[4] is null or r.manufacturer_org_id = v[4])
    -- nhom nhu luc nop neu phieu da khoa va co luu, neu khong thi nhom hien tai
    and (v[5] is null or case when not editable(r.status) and r.extra -> 'snapshot' -> 'master' -> 'package' is not null then (r.extra #>> '{snapshot,master,package,group,id}') = v[5]::text else exists (select 1 from master_item o where o.id = r.package_id and o.group_id = v[5]) end)
    and (num_nonnulls(m, f) = 0 or exists (select 1 from form_version fv join form g on g.id = fv.form_id where fv.id = r.form_version_id and (m is null or g.module_code = m) and (f is null or g.form_code = f)))
    and (al is null or exists (select 1 from iqc_record_lot l where l.record_id = r.id and l.auto_lot = al))
    and (ml is null or exists (select 1 from iqc_record_lot l where l.record_id = r.id and has(l.manufacturer_lot, ml)) or r.lot_schema is null and has(r.lot_no, ml))
    and (con is null or case con when 'NONE' then not exists (select 1 from iqc_conclusion c where c.record_id = r.id and c.final is not null) else exists (select 1 from iqc_conclusion c where c.record_id = r.id and c.final = con) end)
    and (st is null or st = 'ALL' or r.status = st)
    -- hai dieu kien nay giong danh sach phieu (qaf_records)
    and (v_lot is null or has(r.lot_no, v_lot) or exists (select 1 from iqc_record_lot l where l.record_id = r.id and starts_with(l.auto_lot, v_lot)))
    and (q is null or has(r.record_code, q) or has(r.lot_no, q) or has(r.coa_no, q) or has(r.container_no, q) or exists (select 1 from iqc_record_lot l where l.record_id = r.id and l.auto_lot = q)
      or exists (select 1 from master_item o where o.id in (r.package_id, r.supplier_org_id, r.manufacturer_org_id) and has_plain(o.name, q)) or exists (select 1 from master_item o where o.id = r.package_id and has(o.master_code, q)))
    and (not mine or work_kind(u, r) in ('returned', 'reopened', 'draft', 'check', 'approve', 'stuck')));
  cur := ds_current(found_);
  other := case when v_all then 0 else cardinality(found_) - cardinality(cur) end;
  ids := case when v_all then found_ else cur end;
  cancelled := case when st is null then (select count(*) from iqc_record r where r.id = any(ids) and r.status = 'CANCELLED') else 0 end;
  if cancelled > 0 then ids := array(select r.id from iqc_record r where r.id = any(ids) and r.status <> 'CANCELLED'); end if;
end $$;

-- Dem so dong tung loai cua tung phieu, theo tap hop, tach khoi phan doc dong (ds_record).
create function qaf.ds_count(p_ids bigint[]) returns table (id bigint, n_field integer, n_lot integer, n_ind integer, n_cond integer, n_sample integer, n_flow integer) language sql stable set search_path to qaf, pg_temp as $$
  with items as materialized (
    select f.id as form_id, i.v ->> 'kind' as kind, i.v ->> 'key' as key, c.key is not null as core from form_version f cross join lateral jsonb_array_elements(coalesce(f.layout -> 'groups', '[]')) g(v) cross join lateral jsonb_array_elements(coalesce(g.v -> 'items', '[]')) i(v)
      left join core_fields() c on c.key = i.v ->> 'key' where f.layout ->> 'schema' = 'form_layout.v2' and f.id in (select r.form_version_id from iqc_record r where r.id = any(p_ids))),
  forms as materialized (
    select f.id, f.layout ->> 'schema' is not distinct from 'form_layout.v2' as built, array(select z.key from items z where z.form_id = f.id and z.kind = 'field' and z.core) as cores, array(select z.key from items z where z.form_id = f.id and z.kind = 'field' and not z.core) as business,
      (select count(*) from items z where z.form_id = f.id and not (z.kind = 'field' and z.key in ('factory', 'received_date', 'package', 'received_qty', 'qty_uom', 'supplier_org', 'manufacturer_org', 'inspection_date', 'note'))) as n,
      (select count(*) from items z where z.form_id = f.id and z.kind = 'field' and z.key in ('production_date', 'lot_no')) as n_lot
      from form_version f where f.id in (select r.form_version_id from iqc_record r where r.id = any(p_ids)))
  select r.id, (f.n - case when r.lot_schema is null then 0 else f.n_lot end + x.n + s.n)::integer, coalesce(l.n, 0)::integer, coalesce(i.n, 0)::integer, coalesce(c.n, 0)::integer, coalesce(m.n, 0)::integer, (coalesce(k.n, 0) + coalesce(h.n, 0))::integer
    from iqc_record r join forms f on f.id = r.form_version_id
    cross join lateral (select count(*) as n from (values ('received_time', r.received_time is not null, true), ('production_date', r.production_date is not null, r.lot_schema is null), ('coa_no', coalesce(r.coa_no, '') <> '', true), ('coa_issue_date', r.coa_issue_date is not null, true),
        ('lot_no', coalesce(r.lot_no, '') <> '', r.lot_schema is null), ('container_no', coalesce(r.container_no, '') <> '', true), ('lid_manufacturer_org', r.lid_manufacturer_org_id is not null, true), ('lid_supplier_org', r.lid_supplier_org_id is not null, true), ('lid_lot_no', coalesce(r.lid_lot_no, '') <> '', true)) z(key, has_value, shown)
      where z.shown and z.key <> all(f.cores) and (not f.built or z.has_value)) x
    cross join lateral (select count(*) as n from jsonb_each(record_values(r.extra)) z where z.key <> all(f.business) and z.value not in ('null', '""')) s
    left join (select record_id, count(*) as n from iqc_record_lot where record_id = any(p_ids) group by 1) l on l.record_id = r.id
    left join (select record_id, count(*) as n from iqc_indicator_result where record_id = any(p_ids) group by 1) i on i.record_id = r.id
    left join (select record_id, count(*) as n from iqc_condition_result where record_id = any(p_ids) group by 1) c on c.record_id = r.id
    left join (select o.record_id, count(*) as n from iqc_indicator_result o join iqc_sample_result y on y.indicator_result_id = o.id where o.record_id = any(p_ids) group by 1) m on m.record_id = r.id
    left join (select record_id, count(*) as n from record_confirmation where record_id = any(p_ids) group by 1) k on k.record_id = r.id
    left join (select record_id, count(*) as n from record_status_history where record_id = any(p_ids) group by 1) h on h.record_id = r.id
   where r.id = any(p_ids) $$;

-- Dau noi dung cua mot phieu: moi lan ghi phieu deu doi. Trang Web doc xong ma dau khac luc dem thi doc lai phieu do.
create function qaf.ds_mark(p_ids bigint[]) returns table (id bigint, mark text) language sql stable set search_path to qaf, pg_temp as $$
  select r.id, r.xmin::text || '.' || r.row_version || '.' || r.confirm_round || '.' || r.status || '.' || extract(epoch from r.updated_at) from iqc_record r where r.id = any(p_ids) $$;

create function qaf.ds_list(u integer, p jsonb, p_list boolean) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare s record; o jsonb;
begin
  select * into s from ds_scope(u, p);
  select jsonb_build_object('records', count(*), 'codes', count(distinct r.record_code), 'rows', jsonb_build_object('RECORD', count(*), 'LOT', coalesce(sum(n.n_lot), 0), 'FIELD', coalesce(sum(n.n_field), 0), 'REPEAT_FIELD', 0, 'INDICATOR', coalesce(sum(n.n_ind), 0),
      'CONDITION', coalesce(sum(n.n_cond), 0), 'SAMPLE', coalesce(sum(n.n_sample), 0), 'WORKFLOW', coalesce(sum(n.n_flow), 0)), 'total', count(*) + coalesce(sum(n.n_lot + n.n_field + n.n_ind + n.n_cond + n.n_sample + n.n_flow), 0),
      'list', case when p_list then coalesce(jsonb_agg(jsonb_build_array(r.id, r.received_date, r.record_code, r.revision_no, r.id = any(s.cur), 1 + n.n_lot + n.n_field + n.n_ind + n.n_cond + n.n_sample + n.n_flow, k.mark) order by r.received_date, r.record_code collate "C", r.revision_no), '[]') end)
    into o from iqc_record r join ds_count(s.ids) n on n.id = r.id left join ds_mark(case when p_list then s.ids else '{}' end) k on k.id = r.id;
  return o || jsonb_build_object('db', (select db_code from db_setting), 'core_no', sync_view(false) -> 'no', 'environment', (select environment from qaf_environment), 'use', s.v_use, 'all', s.v_all, 'words', s.words, 'other', s.other, 'cancelled', s.cancelled,
    'by_status', (select coalesce(jsonb_object_agg(z.st, z.n), '{}') from (select r.status as st, count(*) as n from iqc_record r where r.id = any(s.ids) group by 1) z));
end $$;

-- ---------------------------------------------------------------- Noi dung mot phieu
-- Doi tuong duoc nhac den: nhu luc nop neu co luu, neu khong thi hien tai. null: phieu khong khai.
create function qaf.ds_ref(p_id bigint, p_saved jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$ select case when p_id is null then null when p_saved ->> 'id' = p_id::text then p_saved else master_copy(p_id) end $$;

-- Gia tri da luu cua mot truong, theo kieu cua phien ban truong. Khoa la ten cot; so va ngay de nguyen dang chu.
create function qaf.ds_value(p_version bigint, v jsonb, p_links jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select case when v is null or v in ('null', '""') then '{}'::jsonb else coalesce((select case b.data_type
      when 'int' then jsonb_build_object('v_num', v #>> '{}') when 'decimal' then jsonb_build_object('v_num', v #>> '{}') when 'date' then jsonb_build_object('v_date', v #>> '{}')
      when 'enum' then jsonb_build_object('option_code', v #>> '{}', 'v_text', coalesce((select x ->> 'label' from jsonb_array_elements(w.options) x where x -> 'code' = v limit 1), v #>> '{}'))
      when 'master_ref' then (select jsonb_build_object('master_code', v #>> '{}', 'master_name', n.name, 'v_text', coalesce(n.name, v #>> '{}')) from (select case when p_links -> b.field_key ->> 'code' = v #>> '{}' then p_links -> b.field_key ->> 'name' else (select m.name from master_item m where m.master_code = v #>> '{}') end) n(name))
      else jsonb_build_object('v_text', v #>> '{}') end from field_version w join field_library b on b.id = w.field_id where w.id = p_version), jsonb_build_object('v_text', v #>> '{}')) end $$;

-- Moi muc cua bieu mau chua co cot rieng, roi moi gia tri da luu ma bieu mau khong hien. Khong bo sot gi da luu. src: i nhap, m danh muc, s tieu chuan, y he thong, c tinh toan.
create function qaf.ds_fields(r qaf.iqc_record, f qaf.form_version, p_snap jsonb, p_object jsonb) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  with built as (select f.layout ->> 'schema' is not distinct from 'form_layout.v2' as yes),
  raw as materialized (
    select row_number() over (order by g.n, i.n) as pos, g.v ->> 'key' as grp, g.v ->> 'title' as title, i.v ->> 'kind' as kind, i.v ->> 'key' as key, (i.v ->> 'fv')::bigint as fv, nullif(i.v ->> 'label', '') as label
      from jsonb_array_elements(coalesce(f.layout -> 'groups', '[]')) with ordinality g(v, n) cross join lateral jsonb_array_elements(coalesce(g.v -> 'items', '[]')) with ordinality i(v, n) where (select yes from built)),
  hidden as (select array['factory', 'received_date', 'package', 'received_qty', 'qty_uom', 'supplier_org', 'manufacturer_org', 'inspection_date', 'note'] || case when r.lot_schema is null then '{}'::text[] else array['production_date', 'lot_no'] end as keys),
  core as (select c.key, c.kind as type, c.label, c.pos, to_jsonb(r) ->> case c.kind when 'FK' then c.key || '_id' else c.key end as v from core_fields() c),
  list as (
    select * from raw where not (kind = 'field' and key = any((select keys from hidden)::text[]))
    union all select 100000 + c.pos, null, null, 'field', c.key, null, null from core c where c.key <> all((select keys from hidden)::text[]) and not exists (select 1 from raw where raw.kind = 'field' and raw.key = c.key) and (not (select yes from built) or coalesce(c.v, '') <> '')
    union all select 200000 + s.n, null, 'Giá trị đã lưu, không còn trên biểu mẫu', 'stored', s.key, null, null from (select e.key, e.value, row_number() over () as n from jsonb_each(record_values(r.extra)) e) s
       where s.value not in ('null', '""') and not exists (select 1 from raw where raw.kind = 'field' and raw.key = s.key and s.key not in (select key from core))),
  ver as (select l.*, c.type, c.label as core_label, c.v as core_value, w.id as vid, w.version_no, w.label as ver_label, b.id as bid, b.data_type, coalesce(nullif(u.attrs ->> 'symbol', ''), u.name) as unit
    from list l left join core c on c.key = l.key and l.kind = 'field'
      left join lateral (select x.* from field_version x join field_library y on y.id = x.field_id where case when l.kind = 'stored' then y.field_key = l.key and x.status not in ('DRAFT', 'REVIEW', 'CHECKED') when l.fv is not null then x.id = l.fv else l.kind = 'field' and y.field_key = l.key and y.field_class = 'SYSTEM' and x.status = 'EFFECTIVE' end order by x.version_no desc limit 1) w on true
      left join field_library b on b.id = w.field_id left join master_item u on u.id = w.uom_id)
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('group_id', v.grp, 'group_name', v.title, 'field_code', v.key, 'field_id', v.bid, 'field_version', v.version_no, 'type', v.data_type, 'unit', v.unit,
        'field_name', coalesce(v.label, case v.kind when 'auto' then auto_label(v.key) else coalesce(v.ver_label, v.core_label, v.key) end),
        'src', case v.kind when 'attr' then 'm' when 'auto' then case when v.key ~ '^std_' then 's' when v.key ~ '^record_' then 'y' when v.key ~ '^calc_' then 'c' else 'm' end else 'i' end)
      || case when v.kind = 'auto' then jsonb_build_object('type', 'auto', 'v_text', case when v.key !~ '^record_' and p_snap -> 'loaded' ? ('auto-' || v.key) then p_snap -> 'loaded' ->> ('auto-' || v.key) else auto_value(r, v.key) end)
              when v.kind = 'attr' then ds_value(v.vid, p_object -> 'attrs' -> v.key, p_snap -> 'links')
              when v.kind = 'stored' or v.type is null then ds_value(v.vid, record_values(r.extra) -> v.key, p_snap -> 'links')
              when v.type = 'FK' then (select jsonb_build_object('master_code', z.m ->> 'code', 'master_name', z.m ->> 'name', 'v_text', z.m ->> 'name') from (select ds_ref(v.core_value::bigint, p_snap -> 'master' -> v.key)) z(m))
              when v.type = 'DATE' then jsonb_build_object('v_date', v.core_value) when v.type = 'TIME' then jsonb_build_object('v_text', to_char(v.core_value::time, 'HH24:MI')) else jsonb_build_object('v_text', v.core_value) end) order by v.pos), '[]') from ver v $$;

-- Toan bo mot phieu: b, s, w la phan chung cua cac dong; con lai la tung loai dong. Khoa la ten cot, ma trang thai va ket qua de nguyen, trang Web doi ra chu.
create function qaf.ds_record(r qaf.iqc_record, p_current boolean) returns jsonb language plpgsql stable set search_path to qaf, pg_temp as $$
declare f form_version; g form; c iqc_conclusion; sv standard_set_version; snap jsonb := case when not editable(r.status) and jsonb_typeof(r.extra -> 'snapshot') = 'object' then r.extra -> 'snapshot' else '{}' end; saved jsonb := coalesce(nullif(snap -> 'master', 'null'), '{}'); n integer; l iqc_record_lot;
  pkg jsonb := ds_ref(r.package_id, saved -> 'package'); sup jsonb := ds_ref(r.supplier_org_id, saved -> 'supplier_org'); man jsonb := ds_ref(r.manufacturer_org_id, saved -> 'manufacturer_org'); names jsonb := '{}'; out_ jsonb;
begin
  select * into f from form_version where id = r.form_version_id; select * into g from form where id = f.form_id; select * into c from iqc_conclusion where record_id = r.id; select * into sv from standard_set_version where id = r.standard_set_version_id;
  select count(*) into n from iqc_record_lot where record_id = r.id;
  if n = 1 then select * into l from iqc_record_lot where record_id = r.id; end if;
  if sv.id is not null then       -- ten theo ban phat hanh cua tieu chuan
    select coalesce(jsonb_object_agg(x -> 'indicator' ->> 'code', jsonb_build_array(x -> 'indicator' ->> 'name', case when jsonb_typeof(x -> 'unit') = 'object' then coalesce(nullif(x -> 'unit' ->> 'symbol', ''), x -> 'unit' ->> 'name') end)), '{}') into names
      from jsonb_array_elements(case when jsonb_typeof(sv.release_snapshot -> 'lines') = 'array' then sv.release_snapshot -> 'lines' else '[]' end) x where jsonb_typeof(x -> 'indicator') = 'object';
  end if;
  out_ := jsonb_build_object('id', r.id,
    'b', jsonb_build_object('record_id', r.id, 'record_code', r.record_code, 'revision', r.revision_no, 'rev_state', case when p_current then 'Hiện hành' when is_open(r.status) then 'Đang xử lý' else 'Lịch sử' end, 'module', g.module_code, 'form_code', g.form_code,
      'form_name', coalesce(nullif(f.layout -> 'info' ->> 'title', ''), g.title), 'form_version', f.version_label, 'factory', ds_ref(r.factory_id, saved -> 'factory') ->> 'name', 'received_date', r.received_date, 'inspection_date', r.inspection_date, 'created_at', r.created_at,
      'object_code', pkg ->> 'code', 'object_name', pkg ->> 'name', 'object_group', (pkg -> 'group' ->> 'code') || ' — ' || (pkg -> 'group' ->> 'name'), 'supplier_code', sup ->> 'code', 'supplier', sup ->> 'name', 'manufacturer_code', man ->> 'code', 'manufacturer', man ->> 'name',
      'status', r.status, 'final', c.final, 'created_by', (select coalesce(p.display_name, a.username) from auth_user a left join user_profile p on p.user_id = a.id where a.id = r.created_by), 'record_use', r.data_use),
    's', case when sv.id is not null then jsonb_build_object('std_id', sv.id, 'std_code', (select code from standard_set where id = sv.standard_set_id), 'std_version', sv.version_label) else '{}' end,
    'w', case when r.lot_schema is null then jsonb_build_object('lot_scope', 'Phiếu lập trước W10.8, không khai báo dòng lô') when n = 0 then jsonb_build_object('lot_scope', 'Chưa khai báo lô')
      when n = 1 then jsonb_build_object('lot_scope', 'Lô ' || coalesce(nullif(l.auto_lot, ''), nullif(l.manufacturer_lot, ''), l.line_no::text), 'lot_mode', 'Một lô', 'lot_id', l.id, 'lot_line', l.line_no, 'production_date', l.production_date, 'auto_lot', l.auto_lot, 'manufacturer_lot', l.manufacturer_lot)
      else jsonb_build_object('lot_scope', format('Kiểm tra gộp %s lô, chưa xác định lô của từng mẫu', n), 'lot_mode', 'Gộp nhiều lô (phương thức A)') end,
    'r', jsonb_build_object('received_qty', r.received_qty::text, 'qty_uom', ds_ref(r.qty_uom_id, saved -> 'qty_uom') ->> 'name', 'lot_count', case when r.lot_schema is not null then n end, 'note', r.note, 'rule_version', r.rule_version, 'std_state', r.std_state, 'reopen_reason', r.reopen_reason,
      'names_from', case when saved <> '{}' then 'Snapshot khi nộp' when editable(r.status) then 'Master Data hiện tại (phiếu chưa nộp)' else 'Master Data hiện tại (phiếu khóa trước khi có snapshot)' end,
      'suggested', c.suggested, 'suggested_note', c.suggested_note, 'reason', c.reason, 'acceptance_conditions', c.acceptance_conditions, 'lot_total_qty', c.lot_total_qty::text, 'accepted_qty', c.accepted_qty::text, 'rejected_qty', c.rejected_qty::text, 'partial_scope', c.partial_scope, 'use_conditions', c.use_conditions)
      || (select coalesce(jsonb_object_agg('checked_' || k.level, k.full_name) || jsonb_object_agg('checked_' || k.level || '_at', k.confirmed_at), '{}') from record_confirmation k where k.record_id = r.id and k.round_no = r.confirm_round),
    'l', (select coalesce(jsonb_agg(jsonb_build_object('lot_id', x.id, 'lot_line', x.line_no, 'production_date', x.production_date, 'auto_lot', x.auto_lot, 'manufacturer_lot', x.manufacturer_lot, 'lot_qty', x.lot_qty::text, 'lot_uom', m.name, 'expiry_date', x.expiry_date) order by x.line_no), '[]')
        from iqc_record_lot x left join master_item m on m.id = x.qty_uom_id where x.record_id = r.id),
    'f', ds_fields(r, f, snap, pkg),
    'i', (select coalesce(jsonb_agg(jsonb_build_object('ind_id', i.indicator_id, 'ind_code', m.master_code, 'ind_name', case when names ? m.master_code::text then names -> m.master_code::text ->> 0 else m.name end,
          'defects', i.defect_count, 'ncu', i.nonconforming_units, 'result', i.result, 'result_note', i.eval_note, 'ir', i.id,
          'cells', (select coalesce(jsonb_agg(jsonb_build_array(y.sample_no, y.state, y.value_num::text, y.value_pf, y.judge) order by y.sample_no), '[]') from iqc_sample_result y where y.indicator_result_id = i.id))
        || case when sl.id is null then '{}' else jsonb_build_object('cond_type', sl.condition_type, 'unit', case when names ? m.master_code::text then names -> m.master_code::text ->> 1 else (select coalesce(nullif(z.attrs ->> 'symbol', ''), z.name) from master_item z where z.id = sl.uom_id) end,
            'lower', coalesce(lm.exact, lm.lo)::text, 'upper', coalesce(lm.exact, lm.hi)::text, 'lower_op', case when lm.exact is not null then '=' when lm.lo is not null then case when coalesce(sl.lower_inclusive, sl.limit_inclusive) then '≥' else '>' end end,
            'upper_op', case when lm.exact is not null then '=' when lm.hi is not null then case when coalesce(sl.upper_inclusive, sl.limit_inclusive) then '≤' else '<' end end, 'method', sl.method_text, 'criterion', limits_text(sl), 'sm_method', nullif(sl.sampling_method, 'NONE'),
            'shift', case when jsonb_typeof(sl.sampling_lookup -> 'path') = 'array' and jsonb_array_length(sl.sampling_lookup -> 'path') > 1 then (select string_agg(z.t, ' → ' order by z.n) from jsonb_array_elements_text(sl.sampling_lookup -> 'path') with ordinality z(t, n)) end,
            'sample_amount', sl.sample_amount::text, 'sample_amount_uom', (select coalesce(nullif(z.attrs ->> 'symbol', ''), z.name) from master_item z where z.id = sl.sample_amount_uom_id), 'source_warning', (select string_agg(z.t, '; ' order by z.id) from line_marks(sl, true) z)) end
        || case when a.record_id is null then '{}' else jsonb_build_object('plan_code', (select z.code from sampling_standard z where z.id = av.sampling_standard_id), 'plan_version', av.version_label, 'chosen_letter', a.chosen_letter, 'letter', a.code_letter, 'sample_n', a.sample_n,
            'sample_uom', (select z.name from master_item z where z.id = a.sample_uom_id), 'available', a.available_qty::text, 'unit_state', a.unit_state, 'aql', a.aql::text, 'ac', a.ac, 're', a.re, 'rule', case when a.sample_n = 0 then null when a.accept_rule = 'ALL' then 'Tất cả mẫu phải đạt' else 'Đếm theo Ac/Re' end) end
        order by i.display_order, i.id), '[]')
        from iqc_indicator_result i join master_item m on m.id = i.indicator_id left join iqc_sampling_applied a on a.record_id = r.id and a.indicator_id = i.indicator_id left join standard_line sl on sl.id = a.standard_line_id
          left join sampling_standard_version av on av.id = a.ss_version_id left join lateral (select * from limits(sl) where sl.result_type = 'NUMERIC') lm on true where i.record_id = r.id),
    'c', (select coalesce(jsonb_agg(jsonb_build_object('ind_id', coalesce(p.id, sl.indicator_id), 'ind_code', q.code, 'ind_name', coalesce(names -> q.code ->> 0, p.name, case when sl.id is not null then m.name end, case when e.v is not null then condition_name(x.condition_code) end, x.condition_code), 'method', sl.method_text, 'criterion', case when sl.id is not null then limits_text(sl) end, 'result', x.result) order by x.condition_code collate "C"), '[]')
        from iqc_condition_result x left join lateral (select z.v from jsonb_array_elements(coalesce(f.layout -> 'conditions', '[]')) z(v) where z.v ->> 'code' = x.condition_code limit 1) e on true left join master_item p on p.master_code = e.v ->> 'par'
          cross join lateral (select coalesce(p.master_code, x.condition_code)::text) q(code) left join master_item m on m.master_code = q.code left join standard_line sl on sl.version_id = sv.id and sl.indicator_id = m.id where x.record_id = r.id),
    'e', (select coalesce(jsonb_agg(z.v order by z.at, z.k, z.id), '[]') from (
        select h.at, 0 as k, h.id, jsonb_build_object('event', 'Đổi trạng thái', 'event_by', coalesce(p.display_name, a.username), 'event_at', h.at, 'event_from', h.from_status, 'event_to', h.to_status, 'event_note', h.reason) as v from record_status_history h join auth_user a on a.id = h.by_user left join user_profile p on p.user_id = a.id where h.record_id = r.id
        union all select k.confirmed_at, 1, k.id, jsonb_build_object('event', 'Xác nhận', 'event_round', k.round_no, 'event_level', k.level, 'event_by', k.full_name, 'event_at', k.confirmed_at, 'event_note', k.comment, 'event_hash', left(k.record_version_sha256, 16)) from record_confirmation k where k.record_id = r.id) z));
  return jsonb_strip_nulls(out_);
end $$;

-- ---------------------------------------------------------------- Goi tu trang Web
-- Cac gia tri co trong phieu, ke ca danh muc da ngung dung.
create function public.qaf_dataset_choices() returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := ds_need();
begin
  return jsonb_build_object('db', (select db_code from db_setting), 'history', has_perm(u, 'iqc.export_dataset_history'), 'uses', (select jsonb_agg(jsonb_build_array(x, use_name(x)) order by n) from unnest(ds_uses(u)) with ordinality z(x, n)),
    'forms', (select coalesce(jsonb_agg(jsonb_build_array(g.form_code, g.module_code) order by g.form_code), '[]') from form g where exists (select 1 from iqc_record r join form_version f on f.id = r.form_version_id where f.form_id = g.id)),
    'groups', (select coalesce(jsonb_agg(jsonb_build_array(m.id, m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.type_prefix in ('MGR', 'BGR')),
    'factory', (select coalesce(jsonb_agg(jsonb_build_array(m.id, m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.id in (select factory_id from iqc_record)),
    'object', (select coalesce(jsonb_agg(jsonb_build_array(m.id, m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.id in (select package_id from iqc_record)),
    'supplier', (select coalesce(jsonb_agg(jsonb_build_array(m.id, m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.id in (select supplier_org_id from iqc_record)),
    'manufacturer', (select coalesce(jsonb_agg(jsonb_build_array(m.id, m.master_code, m.name) order by m.master_code), '[]') from master_item m where m.id in (select manufacturer_org_id from iqc_record)));
end $$;

create function public.qaf_dataset_size(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
begin return ds_list(ds_need(), coalesce(p, '{}'), false); end $$;

-- Nhat ky cua lan xuat; doc du lieu phai kem ma nay (trong 2 gio, dung nguoi, dung loai ho so).
create function qaf.ds_ticket(u integer, p_ticket bigint) returns qaf.audit_log language plpgsql stable set search_path to qaf, pg_temp as $$
declare a audit_log;
begin
  select l.* into a from audit_log l join auth_user x on x.username = l.username and x.id = u where l.id = p_ticket and l.action = 'EXPORT' and l.entity = 'iqc_dataset' and l.after ->> 'result' = 'STARTED' and l.at > clock_timestamp() - interval '2 hours';
  if a.id is null then perform refuse('Lần xuất này không còn hiệu lực. Hãy bấm xuất lại.', 'EXPIRED'); end if;
  return a;
end $$;

-- Lan dau: p_ticket null, ghi nhat ky "bat dau". Hoi lai trong cung lan xuat: gui p_ticket, khong ghi them.
create function public.qaf_dataset_begin(p jsonb, p_name text, p_ticket bigint default null) returns jsonb language plpgsql volatile security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := ds_need(); o jsonb; a audit_log;
begin
  if p_name is null or p_name !~ '^QA-FORM_(FAKE|REAL)(_UAT)?_du_lieu_tong_hop_[0-9]{8}_[0-9]{6}\.xlsx$' then perform refuse('Tên tệp không hợp lệ.'); end if;
  if p_ticket is not null then a := ds_ticket(u, p_ticket); end if;
  o := ds_list(u, coalesce(p, '{}'), true);
  if a.id is not null then
    if a.entity_id <> p_name or a.after -> 'filters' <> o -> 'words' then perform refuse('Bộ lọc không còn như lúc bắt đầu xuất. Hãy bấm xuất lại.'); end if;
    return o || jsonb_build_object('ticket', a.id);
  end if;
  insert into audit_log (at, username, action, entity, entity_id, after) select clock_timestamp(), x.username, 'EXPORT', 'iqc_dataset', p_name, jsonb_build_object('type', 'Dữ liệu kiểm tra IQC, một sheet, Long Format', 'result', 'STARTED', 'use', o -> 'use', 'filters', o -> 'words', 'records', o -> 'codes', 'revisions', o -> 'records',
    'rows', o -> 'total', 'rows_by_type', o -> 'rows') from auth_user x where x.id = u returning * into a;
  return o || jsonb_build_object('ticket', a.id);
end $$;

create function public.qaf_dataset_rows(p_ids bigint[], p_ticket bigint) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := ds_need(); a audit_log := ds_ticket(u, p_ticket); cur bigint[]; o jsonb;
begin
  if p_ids is null or cardinality(p_ids) not between 1 and 200 then perform refuse('Mỗi lần đọc từ 1 đến 200 phiếu.'); end if;
  cur := ds_current(p_ids);
  if exists (select 1 from iqc_record r where r.id = any(p_ids) and (r.data_use <> a.after ->> 'use' or r.id <> all(cur) and not has_perm(u, 'iqc.export_dataset_history'))) or a.after ->> 'use' <> all(ds_uses(u)) then perform refuse('Có phiếu nằm ngoài quyền xuất của bạn.', 'NOT_ALLOWED'); end if;
  select coalesce(jsonb_agg(ds_record(r, r.id = any(cur)) || jsonb_build_object('mark', k.mark)), '[]') into o from iqc_record r join ds_mark(p_ids) k on k.id = r.id;
  return jsonb_build_object('core_no', sync_view(false) -> 'no', 'records', o);
end $$;

-- Ket qua do trang Web bao: OK, REFUSED hay FAILED. Moi lan xuat chi ghi mot ket qua.
create function public.qaf_dataset_end(p_ticket bigint, p jsonb) returns boolean language plpgsql volatile security definer set search_path to qaf, pg_temp as $$
declare u integer := ds_need(); a audit_log := ds_ticket(u, p_ticket);
begin
  if coalesce(p ->> 'result', '') not in ('OK', 'REFUSED', 'FAILED') then perform refuse('Kết quả xuất không hợp lệ.'); end if;
  if exists (select 1 from audit_log l where l.entity = 'iqc_dataset' and l.entity_id = a.entity_id and l.after -> 'ticket' = to_jsonb(a.id)) then return false; end if;
  perform audit(u, 'EXPORT', 'iqc_dataset', a.entity_id, null, jsonb_strip_nulls(jsonb_build_object('ticket', a.id, 'result', p ->> 'result', 'reason', left(p ->> 'reason', 500), 'rows_in_file', (left(p ->> 'rows', 12))::bigint, 'bytes', (left(p ->> 'bytes', 15))::bigint, 'seconds', (left(p ->> 'seconds', 8))::numeric)));
  return true;
end $$;

-- ---------------------------------------------------------------- Danh sach phieu ra Excel, PDF
-- p_ids: cac phieu trang Web dang loc (toi da 2000 cho ca tep). p_filters: chu cua bo loc, chi de ghi nhat ky.
create function public.qaf_records_export(p_ids bigint[], p_format text, p_filters text default '') returns jsonb language plpgsql volatile security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord'); o jsonb;
begin
  if p_format is null or p_format not in ('xlsx', 'pdf') then perform refuse('Chỉ xuất được Excel hoặc PDF.'); end if;
  if p_ids is null or cardinality(p_ids) not between 1 and 2000 then perform refuse('Mỗi tệp danh sách có từ 1 đến 2000 phiếu.'); end if;
  if exists (select 1 from iqc_record r where r.id = any(p_ids) and r.data_use <> data_use_now()) then perform refuse('Bạn không có quyền xem phiếu này.', 'NOT_ALLOWED'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'code', r.record_code, 'rev', r.revision_no, 'received', r.received_date, 'inspected', r.inspection_date, 'factory', fa.name, 'form', g.form_code || ' ' || f.version_label, 'object', ob.name, 'supplier', su.name, 'manufacturer', ma.name, 'lots', lot_text(r),
      'qty', num(r.received_qty), 'unit', uo.attrs ->> 'symbol', 'final', c.final, 'status', r.status, 'author', a.username, 'updated', r.updated_at)), '[]') into o
    from iqc_record r join form_version f on f.id = r.form_version_id join form g on g.id = f.form_id join master_item fa on fa.id = r.factory_id join master_item ob on ob.id = r.package_id join auth_user a on a.id = r.created_by left join master_item su on su.id = r.supplier_org_id
      left join master_item ma on ma.id = r.manufacturer_org_id left join master_item uo on uo.id = r.qty_uom_id left join iqc_conclusion c on c.record_id = r.id where r.id = any(p_ids);
  perform audit(u, 'EXPORT', 'iqc_record', 'LIST', null, jsonb_build_object('format', p_format, 'rows', jsonb_array_length(o), 'use', data_use_now(), 'filters', left(coalesce(p_filters, ''), 1000)));
  return jsonb_build_object('use', data_use_now(), 'at', clock_timestamp(), 'titles', (select coalesce(jsonb_object_agg(form_code, title), '{}') from form), 'rows', o);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['qaf_dataset_choices()', 'qaf_dataset_size(jsonb)', 'qaf_dataset_begin(jsonb, text, bigint)', 'qaf_dataset_rows(bigint[], bigint)', 'qaf_dataset_end(bigint, jsonb)', 'qaf_records_export(bigint[], text, text)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
