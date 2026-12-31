-- D2 phan 3: chon tieu chuan, ke hoach lay mau, danh gia mau, chi tieu va de xuat ket luan.
-- Quy tac va cau giai thich giong ban tren may (ER-01..ER-20). He thong chi de xuat; ket luan do nguoi nhap chon.

create function qaf.num(v numeric) returns text
language sql immutable set search_path to '' as $$ select trim_scale(v)::text $$;

create function qaf.version_label(p_version bigint) returns text
language sql stable set search_path to qaf, pg_temp as $$
  select s.code || ' ' || v.version_label from standard_set_version v join standard_set s on s.id = v.standard_set_id where v.id = p_version
$$;

-- ---------------------------------------------------------------- Chon tieu chuan (DEC-168)
-- OK: dung mot phien ban; MISSING: khong co; CONFLICT: nhieu ban cung khop va khong co ngoai le da duyet nao hep hon tat ca.
-- Khong bao gio chon mot ban vi no moi hon, hep hon hay rong hon.
create function qaf.resolve_standard(p_group text, p_object bigint, p_supplier bigint, p_manufacturer bigint, p_factory bigint, p_day date, p_assume bigint default null,
  out state text, out version_id bigint, out candidates bigint[])
language plpgsql stable set search_path to qaf, pg_temp as $$
declare win bigint[];
begin
  with fit as (
    select s.version_id v, s.is_exception x, s.supplier_org_id a, s.manufacturer_org_id b, s.factory_id c
      from standard_scope s join standard_set_version w on w.id = s.version_id join standard_set t on t.id = w.standard_set_id
     where s.object_id = p_object and t.group_code = p_group
       and (s.released and s.valid_from <= p_day and (s.valid_to is null or s.valid_to >= p_day)
            or w.id = p_assume and w.valid_from <= p_day and (w.valid_to is null or w.valid_to >= p_day))
       and (s.supplier_org_id is null or s.supplier_org_id = p_supplier)
       and (s.manufacturer_org_id is null or s.manufacturer_org_id = p_manufacturer)
       and (s.factory_id is null or s.factory_id = p_factory))
  select array(select distinct v from fit order by v),
         array(select distinct s.v from fit s where s.x and not exists (select 1 from fit o where o.v <> s.v and not (
                 (s.a, s.b, s.c) is distinct from (o.a, o.b, o.c) and (o.a is null or o.a is not distinct from s.a)
                 and (o.b is null or o.b is not distinct from s.b) and (o.c is null or o.c is not distinct from s.c))))
    into candidates, win;
  if cardinality(candidates) = 0 then state := 'MISSING';
  elsif cardinality(candidates) = 1 then state := 'OK'; version_id := candidates[1];
  elsif cardinality(win) = 1 then state := 'OK'; version_id := win[1]; candidates := win;
  else state := 'CONFLICT';
  end if;
end $$;

-- ---------------------------------------------------------------- Ke hoach lay mau cua mot dong tieu chuan
create type qaf.sampling_plan as (
  ss_version_id bigint, code_letter varchar(3), sample_n integer, aql numeric(6,3), ac integer, re integer,
  basis text, chosen varchar(3), rule text, units text);

-- Lo co du so mau khong? Chi so khi cung don vi lay mau, khong tu quy doi (QD151).
create function qaf.unit_check(l qaf.standard_line, n integer, p_qty numeric, p_uom bigint, p_available numeric) returns text
language sql immutable set search_path to '' as $$
  select case
    when l.sample_uom_id = p_uom then case when p_qty is null then null when p_qty < n then 'SHORT' else 'FIT' end
    when p_available is not null then case when p_available < n then 'SHORT' else 'FIT' end
    when l.sample_uom_id is not null then case when p_qty is not null and p_uom is not null then 'NEED_UNITS' end
    else 'NO_UNIT' end
$$;

-- Null: khong co ke hoach (dieu kien muc lo, thieu bang, bang ghi N/A). So mau va Ac/Re khong phu thuoc viec so don vi.
create function qaf.plan_for_line(l qaf.standard_line, p_qty numeric, p_uom bigint default null, p_available numeric default null) returns qaf.sampling_plan
language plpgsql stable set search_path to qaf, pg_temp as $$
declare p sampling_plan; v sampling_standard_version; k record;
begin
  if l.id is null or l.sampling_method = 'NONE' then return null; end if;
  if l.sampling_standard_version_id is not null then
    select * into v from sampling_standard_version where id = l.sampling_standard_version_id;
    if v.status not in ('APPROVED', 'SUPERSEDED') then return null; end if;   -- ban da thay the van phuc vu tieu chuan phat hanh cung no
  end if;
  p.rule := 'COUNT';
  if l.sampling_method = 'SM01' then
    p.basis := 'FIXED';
    if v.id is not null then
      select e.sample_n, e.ac, e.re into k from sampling_plan_entry e where e.ss_version_id = v.id and e.method = 'SM01';
      if not found then return null; end if;
      p.ss_version_id := v.id; p.sample_n := k.sample_n; p.ac := k.ac; p.re := k.re;
    elsif l.accept_rule = 'ALL' then
      p.sample_n := l.fixed_n; p.rule := 'ALL';
    elsif coalesce(l.fixed_n, 0) = 0 or l.fixed_ac is null then
      return null;
    else
      p.sample_n := l.fixed_n; p.ac := l.fixed_ac; p.re := coalesce(l.fixed_re, l.fixed_ac + 1);
    end if;
  else
    p.basis := 'STANDARD';
    if v.structure = 'CODE_LETTER' then                                        -- ma chu chon tren dong tieu chuan, so luong lo khong doi no (QD137)
      select * into k from qaf_aql_lookup(v.id, l.code_letter::text, l.aql);
      if not found then return null; end if;
      p.code_letter := k.use_letter; p.sample_n := k.n; p.ac := k.ac; p.re := k.re; p.chosen := l.code_letter;
    elsif v.id is not null and p_qty is not null and l.aql is not null then   -- bang theo so luong lo, phat hanh truoc W10.7
      select e.code_letter, e.sample_n, e.ac, e.re into k from sampling_plan_entry e
       where e.ss_version_id = v.id and e.method = 'SM02' and e.inspection_level = l.inspection_level and e.severity = l.severity and e.aql = l.aql
         and e.lot_min <= p_qty and (e.lot_max is null or e.lot_max >= p_qty) order by e.lot_min desc limit 1;
      if not found then return null; end if;
      p.code_letter := k.code_letter; p.sample_n := k.sample_n; p.ac := k.ac; p.re := k.re;
    else
      return null;
    end if;
    p.ss_version_id := v.id; p.aql := l.aql;
  end if;
  p.units := unit_check(l, p.sample_n, p_qty, p_uom, p_available);
  return p;
end $$;

-- ---------------------------------------------------------------- Muc 1: tung mau
create function qaf.parse_cell(p_raw text, p_type text, p_na boolean, out state text, out value_num numeric, out value_pf text, out error text)
language plpgsql immutable set search_path to '' as $$
declare r text := btrim(coalesce(p_raw, ''), E' \t\r\n'); u text := upper(r);
begin
  state := 'EMPTY';
  if r = '' then return; end if;
  if u in ('N/A', 'NA', 'N.A') then
    if p_na then state := 'NA'; else error := 'N/A không được phép theo tiêu chuẩn'; end if;
  elsif p_type = 'PASS_FAIL' then
    if u in ('PASS', 'FAIL') then state := 'ENTERED'; value_pf := u; else error := 'Chỉ nhận Đạt (PASS) hoặc Không đạt (FAIL)'; end if;
  elsif r !~ '^-?[0-9]+([.,][0-9]+)?$' then
    error := 'Chỉ nhận số hợp lệ (ví dụ 12.5)';
  elsif length(r) > 60 or abs(replace(r, ',', '.')::numeric) >= 1e11 then
    error := 'Số quá lớn';
  else
    state := 'ENTERED'; value_num := replace(r, ',', '.')::numeric;
  end if;
end $$;

-- Gioi han cua dong so do. Ca ba deu trong: tieu chuan chua cho gioi han dung duoc.
create function qaf.limits(l qaf.standard_line, out lo numeric, out hi numeric, out exact numeric)
language sql immutable set search_path to '' as $$
  select case when l.condition_type = 'RANGE_NOMINAL' and num_nulls(l.nominal, l.tol_minus, l.tol_plus) = 0 then l.nominal - l.tol_minus
              when l.condition_type = 'RANGE_MINMAX' and num_nulls(l.limit_min, l.limit_max) = 0 or l.condition_type = 'MIN_ONLY' then l.limit_min end,
         case when l.condition_type = 'RANGE_NOMINAL' and num_nulls(l.nominal, l.tol_minus, l.tol_plus) = 0 then l.nominal + l.tol_plus
              when l.condition_type = 'RANGE_MINMAX' and num_nulls(l.limit_min, l.limit_max) = 0 or l.condition_type = 'MAX_ONLY' then l.limit_max end,
         case when l.condition_type = 'EXACT' then l.exact_value end
$$;

-- Khong lam tron truoc khi so (ER-11). Mau dinh tinh do nguoi danh gia (ER-12).
create function qaf.judge_cell(l qaf.standard_line, p_state text, p_num numeric, p_pf text) returns text
language plpgsql immutable set search_path to qaf, pg_temp as $$
declare m record;
begin
  if p_state <> 'ENTERED' or l.id is null then return null; end if;
  if l.result_type = 'PASS_FAIL' then return p_pf; end if;
  select * into m from limits(l);
  if p_num is null or num_nonnulls(m.lo, m.hi, m.exact) = 0 then return null; end if;
  if m.exact is not null then return case when p_num = m.exact then 'PASS' else 'FAIL' end; end if;
  if m.lo is not null and not (p_num > m.lo or p_num = m.lo and coalesce(l.lower_inclusive, l.limit_inclusive))
     or m.hi is not null and not (p_num < m.hi or p_num = m.hi and coalesce(l.upper_inclusive, l.limit_inclusive)) then return 'FAIL'; end if;
  return 'PASS';
end $$;

-- ---------------------------------------------------------------- Muc 2: tung chi tieu
create function qaf.evaluate_indicator(l qaf.standard_line, p qaf.sampling_plan, n_cells integer, n_entered integer, n_na integer, n_fail integer,
  out result text, out defects integer, out note text)
language plpgsql immutable set search_path to qaf, pg_temp as $$
begin
  if l.id is null then result := 'NO_STANDARD'; note := 'Chưa có dòng tiêu chuẩn cho chỉ tiêu này'; return; end if;
  if p.sample_n is null then result := 'NO_STANDARD'; note := 'Chưa xác định được kế hoạch lấy mẫu (thiếu dữ liệu AQL hoặc số lượng)'; return; end if;
  if l.result_type = 'NUMERIC' and (select num_nonnulls(m.lo, m.hi, m.exact) from limits(l) m) = 0 then
    result := 'NO_STANDARD'; note := 'Tiêu chuẩn chưa có giới hạn cho chỉ tiêu số đo'; return;
  end if;
  defects := n_fail;
  if n_entered + n_na < n_cells or n_cells < p.sample_n then
    result := 'INCOMPLETE'; note := format('Mới nhập %s/%s mẫu', n_entered + n_na, p.sample_n);
  elsif p.units = 'NEED_UNITS' then
    result := 'INCOMPLETE'; note := 'Số lượng lô tính theo đơn vị khác đơn vị lấy mẫu; cần khai báo số đơn vị lấy mẫu có trong lô';
  elsif p.units = 'SHORT' then
    result := 'INCOMPLETE'; note := format('Kế hoạch cần %s mẫu nhưng lô có ít hơn. Hệ thống không giảm số mẫu và không tự đánh giá; cần xử lý theo quy định được phê duyệt', p.sample_n);
  elsif n_entered = 0 and n_na > 0 then
    result := 'NA'; defects := 0; note := 'Tất cả mẫu N/A';
  elsif p.rule = 'ALL' then
    result := case when n_fail = 0 then 'PASS' else 'FAIL' end;
    note := case when n_fail = 0 then format('Cả %s mẫu đều đạt', n_entered) else format('%s mẫu không đạt; quy tắc yêu cầu tất cả mẫu phải đạt', n_fail) end;
  elsif n_fail <= p.ac then
    result := 'PASS'; note := format('%s không phù hợp ≤ Ac %s', n_fail, p.ac);
  else
    result := 'FAIL'; note := format('%s không phù hợp > Ac %s (Re %s)', n_fail, p.ac, p.re);
  end if;
end $$;

-- ---------------------------------------------------------------- Tinh lai ca phieu (ER-09)
-- Mot o: p_raw la chu moi go; null thi giu gia tri dang luu. O nao cung danh gia lai theo tieu chuan hien tai.
create function qaf.eval_cell(l qaf.standard_line, p_raw text, p_state text, p_num numeric, p_pf text,
  out state text, out value_num numeric, out value_pf text, out judge text, out error text)
language plpgsql immutable set search_path to qaf, pg_temp as $$
declare v_type text := coalesce(l.result_type, 'NUMERIC');
begin
  if p_raw is not null then
    select c.state, c.value_num, c.value_pf, c.error into state, value_num, value_pf, error from parse_cell(p_raw, v_type, coalesce(l.na_allowed, false)) c;
  else
    state := coalesce(p_state, 'EMPTY');
    if state = 'ENTERED' then value_num := p_num; value_pf := p_pf; end if;
  end if;
  if state = 'ENTERED' and (v_type = 'PASS_FAIL' and value_pf is null or v_type = 'NUMERIC' and value_num is null) then   -- tieu chuan doi cach ghi ket qua
    state := 'EMPTY'; value_num := null; value_pf := null;
  end if;
  judge := judge_cell(l, state, value_num, value_pf);
  value_num := round(value_num, 6);
end $$;

-- Mot chi tieu: ke hoach, cac o mau, ket qua. errs, drops: loi va dieu can hoi, gom lai cho ca phieu.
create function qaf.rebuild_indicator(r qaf.iqc_record, p_indicator bigint, p_name text, p_order integer, p_version bigint, p_many boolean,
  p_samples jsonb, p_units jsonb, p_confirm boolean, out result text, out errs text[], out drops text)
language plpgsql set search_path to qaf, pg_temp as $$
declare
  l standard_line; a iqc_sampling_applied; p sampling_plan; i iqc_indicator_result; c record; e record;
  have numeric; unsized boolean; n integer; extra integer; u text;
begin
  select * into l from standard_line x where x.version_id = p_version and x.indicator_id = p_indicator;
  select * into a from iqc_sampling_applied x where x.record_id = r.id and x.indicator_id = p_indicator;
  select * into i from iqc_indicator_result x where x.record_id = r.id and x.indicator_id = p_indicator;
  u := coalesce(l.sample_uom_id, 0)::text;                                     -- 0: tieu chuan khong khai bao don vi lay mau
  have := case when p_units ? u then (p_units ->> u)::numeric
               when a.sample_uom_id is not distinct from l.sample_uom_id then a.available_qty end;
  -- Bang tra theo so luong MOT lo thi khong tra bang tong cua nhieu lo (QD229).
  unsized := p_many and l.sampling_method = 'SM02' and exists (select 1 from sampling_standard_version v where v.id = l.sampling_standard_version_id and v.structure <> 'CODE_LETTER');
  if unsized is not true then p := plan_for_line(l, r.received_qty, r.qty_uom_id, have); end if;
  n := coalesce(p.sample_n, case when unsized and exists (select 1 from iqc_sample_result s where s.indicator_result_id = i.id and s.state <> 'EMPTY') then a.sample_n end, 0);

  insert into iqc_sampling_applied as t (record_id, indicator_id, standard_line_id, ss_version_id, code_letter, sample_n, aql, ac, re, basis, chosen_letter, accept_rule, lot_short, available_qty, sample_uom_id, unit_state)
  values (r.id, p_indicator, l.id, p.ss_version_id, p.code_letter, n, p.aql, p.ac, p.re, coalesce(p.basis, 'MISSING'), p.chosen, p.rule, coalesce(p.units = 'SHORT', false),
          case when l.sample_uom_id = r.qty_uom_id then null else have end, l.sample_uom_id, p.units)
  on conflict on constraint iqc_sampling_applied_pkey do update set standard_line_id = excluded.standard_line_id, ss_version_id = excluded.ss_version_id, code_letter = excluded.code_letter,
    sample_n = excluded.sample_n, aql = excluded.aql, ac = excluded.ac, re = excluded.re, basis = excluded.basis, chosen_letter = excluded.chosen_letter, accept_rule = excluded.accept_rule,
    lot_short = excluded.lot_short, available_qty = excluded.available_qty, sample_uom_id = excluded.sample_uom_id, unit_state = excluded.unit_state
  where (t.*) is distinct from (excluded.*);
  if i.id is null then
    insert into iqc_indicator_result (record_id, indicator_id, display_order) values (r.id, p_indicator, p_order) returning * into i;
  end if;

  if not p_confirm then
    select count(*) into extra from (
      select s.sample_no from iqc_sample_result s where s.indicator_result_id = i.id and s.sample_no > n and s.state <> 'EMPTY'
      union select x.key::integer from jsonb_each_text(coalesce(p_samples, '{}')) x where x.key::integer > n and btrim(coalesce(x.value, ''), E' \t\r\n') <> '') q;
    if extra > 0 then drops := format('%s: số mẫu là %s nhưng đã có %s ô nhập thừa', p_name, n, extra); end if;
  end if;
  delete from iqc_sample_result s where s.indicator_result_id = i.id and s.sample_no > n;
  with cell as (
    select g.no, x.* from generate_series(1, n) g(no) left join iqc_sample_result s on s.indicator_result_id = i.id and s.sample_no = g.no
      cross join lateral eval_cell(l, p_samples ->> g.no::text, s.state, s.value_num, s.value_pf) x),
  written as (
    insert into iqc_sample_result as t (indicator_result_id, sample_no, state, value_num, value_pf, judge) select i.id, cell.no, cell.state, cell.value_num, cell.value_pf, cell.judge from cell
    on conflict on constraint iqc_sample_result_pkey do update set state = excluded.state, value_num = excluded.value_num, value_pf = excluded.value_pf, judge = excluded.judge
    where (t.state, t.value_num, t.value_pf, t.judge) is distinct from (excluded.state, excluded.value_num, excluded.value_pf, excluded.judge))
  select count(*)::integer as cells, (count(*) filter (where state = 'ENTERED'))::integer as entered, (count(*) filter (where state = 'NA'))::integer as na,
         (count(*) filter (where judge = 'FAIL'))::integer as failed, array_agg(format('%s — mẫu %s: %s', p_name, no, error) order by no) filter (where error is not null) as bad into c from cell;
  errs := c.bad;
  select * into e from evaluate_indicator(l, p, c.cells, c.entered, c.na, c.failed);
  result := e.result;
  update iqc_indicator_result x set display_order = p_order, result = e.result, defect_count = e.defects, nonconforming_units = e.defects, eval_note = e.note
   where x.id = i.id and (x.display_order, x.result, x.defect_count, x.nonconforming_units, x.eval_note) is distinct from (p_order, e.result, e.defects, e.defects, e.note);
end $$;

-- Dieu kien nhan lo cua mot phieu: bieu mau khai bao truoc, roi den cac dieu kien khac cua tieu chuan theo ma rieng cua chung.
-- Chua co tieu chuan thi giu cac dieu kien phieu dang co.
create function qaf.conditions_of(p_record bigint, p_layout jsonb, p_version bigint) returns table (code text, label text, par_id bigint, pos bigint)
language sql stable set search_path to qaf, pg_temp as $$
  with form as (
    select e.v ->> 'code' as code, m.id as par_id, row_number() over (order by coalesce((e.v ->> 'order')::numeric, 0), e.pos) as pos
      from jsonb_array_elements(coalesce(p_layout -> 'conditions', '[]')) with ordinality e(v, pos) left join master_item m on m.master_code = e.v ->> 'par'),
  more as (
    select m.master_code::text as code, m.name as label, m.id as par_id, 1000 + row_number() over (order by l.display_order, l.id) as pos
      from standard_line l join master_item m on m.id = l.indicator_id
     where p_layout ->> 'indicator_source' = 'STANDARD' and l.version_id = p_version and l.condition_type = 'CONDITION_LOT' and l.indicator_id not in (select f.par_id from form f where f.par_id is not null)
    union all
    select c.condition_code, coalesce(m.name, c.condition_code), null, 1000 + row_number() over (order by c.condition_code collate "C")
      from iqc_condition_result c left join master_item m on m.master_code = c.condition_code and m.type_prefix = 'PAR'
     where p_layout ->> 'indicator_source' = 'STANDARD' and p_version is null and c.record_id = p_record and c.condition_code not in (select f.code from form f))
  select f.code, case f.code when 'PACKAGING' then 'Điều kiện bao bì' when 'VEHICLE' then 'Phương tiện vận chuyển' when 'SHELF_LIFE' then 'Hạn sử dụng' else f.code end, f.par_id, f.pos from form f
  union all select * from more
$$;

-- Ca phieu. Nguoi goi da khoa dong phieu va da ghi phan dau phieu.
-- p_old: dong phieu truoc khi ghi, de biet doi tuong hay ngay co doi khong. p_samples {chi tieu: {so mau: chu da go}}, p_conds {ma: gia tri},
-- p_units {don vi lay mau hoac 0: so don vi trong lo}; khong gui thi giu gia tri dang luu. p_confirm: nguoi dung da dong y bo cac o thua.
create function qaf.rebuild(p_record bigint, p_old qaf.iqc_record default null, p_samples jsonb default null, p_conds jsonb default null, p_units jsonb default null,
  p_confirm boolean default false, p_refresh boolean default false) returns void
language plpgsql set search_path to qaf, pg_temp as $$
declare
  c_rule constant text := 'RULES-ONL-1';
  r iqc_record; o iqc_record; f form_version; k record; s record; q record;
  v_state text; v_version bigint; by_standard boolean; many boolean; v text;
  errs text[] := '{}'; drops text[] := '{}'; missing text[] := '{}'; fails text[] := '{}'; probs text[] := '{}';
begin
  select * into r from iqc_record where id = p_record;
  if p_old.id is null then o := r; else o := p_old; end if;
  select * into f from form_version where id = r.form_version_id;
  by_standard := coalesce(nullif(f.layout ->> 'indicator_source', ''), 'FORM') = 'STANDARD';

  -- Tieu chuan duoc chon mot lan va giu nguyen. Chon lai khi doi tuong, nha cung cap, nha san xuat, nha may hoac ngay kiem tra doi, khi truoc do
  -- thieu hoac xung dot, khi bi thu hoi, hoac khi nguoi nhap yeu cau. Phieu mo lai luon giu tieu chuan cua Revision truoc (DEC-168, DEC-252).
  if not p_refresh and r.standard_set_version_id is not null and o.std_state = 'OK' and o.standard_set_version_id = r.standard_set_version_id
     and (r.revision_no > 1 or exists (select 1 from standard_set_version x where x.id = r.standard_set_version_id and x.status = 'APPROVED')
          and (o.package_id, o.supplier_org_id, o.manufacturer_org_id, o.factory_id, o.inspection_date) is not distinct from (r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date)) then
    v_state := 'OK'; v_version := r.standard_set_version_id;
  else
    select x.state, x.version_id into v_state, v_version
      from resolve_standard(coalesce(nullif(f.layout ->> 'standard_group', ''), 'STD02'), r.package_id, r.supplier_org_id, r.manufacturer_org_id, r.factory_id, r.inspection_date) x;
  end if;
  update iqc_record x set std_state = v_state, standard_set_version_id = v_version, rule_version = c_rule
   where x.id = p_record and (x.std_state::text, x.standard_set_version_id, x.rule_version::text) is distinct from (v_state, v_version, c_rule);
  many := r.lot_schema is not null and (select count(*) > 1 from iqc_record_lot x where x.record_id = p_record);

  if by_standard and v_version is null then
    -- Chua danh gia duoc gi: chi tieu va gia tri da nhap o lai tren phieu.
    update iqc_sample_result x set judge = null from iqc_indicator_result i where i.id = x.indicator_result_id and i.record_id = p_record and x.judge is not null;
    update iqc_sampling_applied set standard_line_id = null, basis = 'MISSING', lot_short = false, unit_state = null where record_id = p_record;
    update iqc_indicator_result set result = 'NO_STANDARD', defect_count = null, nonconforming_units = null,
      eval_note = 'Giá trị đã nhập được giữ, chưa đánh giá vì chưa xác định được tiêu chuẩn' where record_id = p_record;
    missing := array(select m.name from iqc_indicator_result i join master_item m on m.id = i.indicator_id where i.record_id = p_record order by i.display_order, i.indicator_id);
  elsif by_standard then
    -- Chi tieu, dieu kien khong con trong tieu chuan: hoi truoc khi bo; nhat ky van giu gia tri.
    for k in select i.id, i.indicator_id, m.name, (select count(*) from iqc_sample_result x where x.indicator_result_id = i.id and x.state <> 'EMPTY') as entered
               from iqc_indicator_result i join master_item m on m.id = i.indicator_id where i.record_id = p_record
                and not exists (select 1 from standard_line x where x.version_id = v_version and x.indicator_id = i.indicator_id and x.condition_type <> 'CONDITION_LOT')
              order by i.display_order, i.indicator_id loop
      if k.entered > 0 then drops := drops || format('%s: không có trong tiêu chuẩn đang áp dụng nhưng đã nhập %s mẫu', k.name, k.entered); end if;
      delete from iqc_sample_result where indicator_result_id = k.id;
      delete from iqc_indicator_result where id = k.id;
      delete from iqc_sampling_applied where record_id = p_record and indicator_id = k.indicator_id;
    end loop;
    with gone as (delete from iqc_condition_result c where c.record_id = p_record and not exists (select 1 from conditions_of(p_record, f.layout, v_version) x where x.code = c.condition_code) returning c.result)
    select count(*) filter (where result <> 'INCOMPLETE') as n into k from gone;
    if k.n > 0 then drops := drops || 'có điều kiện nhận lô không còn trong tiêu chuẩn đang áp dụng'::text; end if;
    if p_confirm then drops := '{}'; end if;
  end if;

  for k in
    select m.id, m.name, row_number() over (order by j.ord, j.pos)::integer as ord from (
      select x.indicator_id as id, x.display_order::numeric as ord, x.id as pos from standard_line x where by_standard and x.version_id = v_version and x.condition_type <> 'CONDITION_LOT'
      union all
      select m.id, coalesce((e.v ->> 'order')::numeric, 0), e.pos from jsonb_array_elements(coalesce(f.layout -> 'indicators', '[]')) with ordinality e(v, pos) join master_item m on m.master_code = e.v ->> 'par' where not by_standard) j
      join master_item m on m.id = j.id order by ord
  loop
    select * into s from rebuild_indicator(r, k.id, k.name, k.ord, v_version, many, p_samples -> k.id::text, p_units, p_confirm);
    errs := errs || s.errs; drops := drops || s.drops;
    if s.result in ('INCOMPLETE', 'NO_STANDARD') then missing := missing || k.name; elsif s.result = 'FAIL' then fails := fails || k.name; end if;
  end loop;
  drops := array_remove(drops, null);
  if cardinality(errs) > 0 then perform refuse(array_to_string(errs, E'\n'), 'REFUSED', to_jsonb(errs)); end if;
  if cardinality(drops) > 0 then
    v := 'Số mẫu đã thay đổi theo kế hoạch lấy mẫu mới: ' || array_to_string(drops, '; ') || '.';
    perform refuse(v, 'NEED_CONFIRM', jsonb_build_object('messages', jsonb_build_array(v), 'choices', jsonb_build_array('keep')));
  end if;

  -- Dieu kien muc lo
  for k in select x.*, c.result as old, coalesce(l.na_allowed, false) as na_ok, upper(btrim(coalesce(p_conds ->> x.code, ''))) as typed from conditions_of(p_record, f.layout, v_version) x
             left join iqc_condition_result c on c.record_id = p_record and c.condition_code = x.code
             left join standard_line l on l.version_id = v_version and l.indicator_id = x.par_id order by x.pos loop
    v := coalesce(k.old, 'INCOMPLETE');
    if p_conds ? k.code then
      if k.typed in ('', 'INCOMPLETE') then v := 'INCOMPLETE';
      elsif k.typed in ('PASS', 'FAIL') then v := k.typed;
      elsif k.typed not in ('NA', 'N/A') then errs := errs || format('%s: giá trị không hợp lệ.', k.label);
      elsif k.na_ok then v := 'NA';
      else errs := errs || format('%s: N/A không được phép theo tiêu chuẩn (AQL-R08).', k.label);
      end if;
    elsif v = 'NA' and v_version is not null and not k.na_ok then
      v := 'INCOMPLETE';
    end if;
    insert into iqc_condition_result as t (record_id, condition_code, result) values (p_record, k.code, v)
    on conflict on constraint iqc_condition_result_pkey do update set result = excluded.result where t.result <> excluded.result;
    if v = 'INCOMPLETE' then missing := missing || k.label; elsif v = 'FAIL' then fails := fails || k.label; end if;
  end loop;
  if cardinality(errs) > 0 then perform refuse(array_to_string(errs, E'\n'), 'REFUSED', to_jsonb(errs)); end if;

  -- Muc 3: chi de xuat Dat; con lai chi neu ly do (ER-14..16)
  if v_state = 'MISSING' then probs := probs || 'thiếu bộ tiêu chuẩn áp dụng'::text; elsif v_state = 'CONFLICT' then probs := probs || 'xung đột bộ tiêu chuẩn'::text; end if;
  if cardinality(missing) > 0 then probs := probs || ('chưa đủ dữ liệu: ' || array_to_string(missing, '; ')); end if;
  if cardinality(probs) > 0 then v := 'Chưa đề xuất — ' || array_to_string(probs, '; ');
  elsif cardinality(fails) > 0 then v := 'Có chỉ tiêu không đạt: ' || array_to_string(fails, '; ') || '. Người nhập chọn Không đạt, Tạm chấp nhận hoặc Tạm chấp nhận một phần.';
  else v := 'Mọi chỉ tiêu đạt (hoặc N/A được phép), điều kiện mức lô đạt, tiêu chuẩn đầy đủ.';
  end if;
  insert into iqc_conclusion as t (record_id, suggested, suggested_note, suggested_rule_version)
  values (p_record, case when cardinality(probs) + cardinality(fails) = 0 then 'ACCEPT' end, v, c_rule)
  on conflict on constraint iqc_conclusion_pkey do update set suggested = excluded.suggested, suggested_note = excluded.suggested_note, suggested_rule_version = excluded.suggested_rule_version
  where (t.suggested, t.suggested_note, t.suggested_rule_version) is distinct from (excluded.suggested, excluded.suggested_note, excluded.suggested_rule_version);
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
