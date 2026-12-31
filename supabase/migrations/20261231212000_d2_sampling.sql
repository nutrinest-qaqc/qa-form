-- D3-05 phan 1: ke hoach lay mau tren Web. SM01 khai bao ngay tai chi tieu; SM02 la bo hai bang ma co mau va AQL, co phien ban.
-- Cung quy tac va cau chu voi ban LOCAL. Chi ghi o DB01; DB02 nhan qua goi dong bo. Khong co gia tri AQL nao nam trong ma nguon.

-- ---------------------------------------------------------------- Viec nho dung chung voi tieu chuan
create function qaf.sv_name(s text) returns text language sql immutable set search_path to '' as $$
  select case s when 'DRAFT' then 'Nháp' when 'REVIEW' then 'Chờ duyệt' when 'APPROVED' then 'Đã phát hành' when 'SUPERSEDED' then 'Đã thu hồi' when 'RETIRED' then 'Ngừng sử dụng' else s end $$;
create function qaf.severity_name(s text) returns text language sql immutable set search_path to '' as $$ select case s when 'NORMAL' then 'Thường' when 'TIGHTENED' then 'Ngặt' when 'REDUCED' then 'Giảm' else s end $$;
create function qaf.plan_label(p_id bigint) returns text language sql stable set search_path to qaf, pg_temp as $$
  select s.code || ' ' || v.version_label from sampling_standard_version v join sampling_standard s on s.id = v.sampling_standard_id where v.id = p_id $$;
create function qaf.username(p_id integer) returns text language sql stable set search_path to qaf, pg_temp as $$ select username::text from auth_user where id = p_id $$;
create function qaf.new_code(p_prefix text) returns text language plpgsql set search_path to qaf, pg_temp as $$
declare n integer;
begin
  insert into code_counter (prefix) values (p_prefix) on conflict do nothing;
  update code_counter set last_no = last_no + 1 where prefix = p_prefix returning last_no into n;
  return p_prefix || '-' || lpad(n::text, 6, '0');
end $$;
-- [truoc, sau] cua nhung muc khac nhau
create function qaf.changed(a jsonb, b jsonb) returns jsonb language sql immutable set search_path to '' as $$
  select jsonb_build_array(coalesce(jsonb_object_agg(k.k, coalesce(a -> k.k, 'null')), '{}'), coalesce(jsonb_object_agg(k.k, coalesce(b -> k.k, 'null')), '{}'))
    from (select jsonb_object_keys(a || b) as k) k where coalesce(a -> k.k, 'null') <> coalesce(b -> k.k, 'null') $$;
create function qaf.db_refusal(p_constraint text, p_message text) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  perform refuse(case p_constraint when 'ex_std_scope_overlap' then 'Đã có tiêu chuẩn khác được phát hành cho đúng phạm vi này trong khoảng hiệu lực trùng nhau.' when 'uq_std_scope' then 'Phạm vi này đã được khai báo.'
    when 'uq_std_version_label' then 'Phiên bản này đã tồn tại.' when 'uq_sampling_version_label' then 'Phiên bản này đã tồn tại.' when 'uq_standard_line_indicator' then 'Chỉ tiêu này đã có trong phiên bản.'
    when 'uq_code_letter' then 'Mã cỡ mẫu bị trùng.' when 'uq_aql_cell' then 'Mức AQL bị trùng.' else 'Cơ sở dữ liệu từ chối thao tác: ' || left(split_part(p_message, E'\n', 1), 200) end);
end $$;
create function qaf.wants(p_ok boolean) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin if p_ok is not true then perform refuse('Bạn không có quyền thực hiện thao tác này.', 'NOT_ALLOWED'); end if; end $$;
-- Ban nguoi dung dang mo con dung trang thai va chua bi ai sua
create function qaf.still(p_status text, p_want text, p_row integer, p_seen text) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  if p_status is distinct from p_want then perform refuse('Phiên bản không ở trạng thái phù hợp. Phiên bản đã phát hành không sửa được; hãy tạo phiên bản mới.', 'STALE'); end if;
  if nullif(p_seen, '') is not null and p_seen <> p_row::text then perform refuse('Phiên bản đã được người khác thay đổi sau khi bạn mở. Hãy tải lại trang.', 'CHANGED'); end if;
end $$;
create function qaf.old_plan() returns text language sql immutable set search_path to '' as $$
  select 'Kế hoạch lấy mẫu dạng cũ chỉ còn để đọc (QD219, UP05). SM01: khai báo số mẫu ngay ở chỉ tiêu. SM02: dùng bộ hai bảng mã cỡ mẫu và AQL.' $$;
create function qaf.std_show(p jsonb) returns text language sql immutable set search_path to '' as $$
  select case when p ->> 'show' in ('history', 'all') then p ->> 'show' when p ->> 'status' in ('SUPERSEDED', 'RETIRED') or p ->> 'period' = 'ENDED' then 'history' else '' end $$;
create function qaf.in_use(p_status text, p_to date) returns boolean language sql stable set search_path to qaf, pg_temp as $$ select p_status in ('DRAFT', 'REVIEW') or p_status = 'APPROVED' and (p_to is null or p_to >= today()) $$;
create function qaf.period_text(p_status text, p_from date, p_to date) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when p_status <> 'APPROVED' then null when p_from > today() then 'Chưa đến ngày hiệu lực' when p_to < today() then 'Đã hết hiệu lực' else 'Đang hiệu lực' end $$;
create function qaf.std_history(p_entities text[], p_ids text[]) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'user', a.username, 'action', a.action, 'id', a.entity_id, 'before', a.before, 'after', a.after) order by a.id desc), '[]')
    from (select * from audit_log where entity = any(p_entities) and entity_id = any(p_ids) order by id desc limit 40) a $$;

-- Phan thong tin chung cua mot phien ban, doc tu o nhap. errs: {o: loi}
create function qaf.version_input(p jsonb, p_std boolean, out d jsonb, out errs jsonb) language plpgsql stable set search_path to qaf, pg_temp as $$
declare a record; b record; v_label text := squash(p ->> 'version_label'); v_mode text := nullif(p ->> 'inspection_mode', '');
begin
  errs := '{}';
  if v_label is null then errs := errs || '{"version_label": "Bắt buộc nhập."}'; elsif length(v_label) > 20 then errs := errs || '{"version_label": "Tối đa 20 ký tự."}'; end if;
  select * into a from parse_day(p ->> 'valid_from'); select * into b from parse_day(p ->> 'valid_to');
  if a.error is not null then errs := errs || jsonb_build_object('valid_from', a.error); elsif a.d is null then errs := errs || '{"valid_from": "Bắt buộc nhập."}'; end if;
  if b.error is not null then errs := errs || jsonb_build_object('valid_to', b.error); elsif b.d < a.d then errs := errs || '{"valid_to": "Ngày hết hiệu lực phải sau hoặc bằng ngày bắt đầu."}'; end if;
  if strip(p ->> 'source_reference') is null then errs := errs || '{"source_reference": "Bắt buộc nhập."}'; end if;
  d := jsonb_build_object('version_label', v_label, 'valid_from', a.d, 'valid_to', b.d, 'source_reference', strip(p ->> 'source_reference'), 'note', strip(p ->> 'note'));
  if p_std then
    if nullif(p ->> 'nsx_rule', '') not in ('REQUIRED', 'NOT_APPLICABLE') then errs := errs || '{"nsx_rule": "Lựa chọn không có trong danh sách."}'; end if;
    if nullif(p ->> 'mfr_lot_rule', '') not in ('REQUIRED', 'OPTIONAL') then errs := errs || '{"mfr_lot_rule": "Lựa chọn không có trong danh sách."}'; end if;
    if nullif(p ->> 'lot_eval_mode', '') not in ('POOLED', 'PER_LOT') then errs := errs || '{"lot_eval_mode": "Lựa chọn không có trong danh sách."}'; end if;
    d := d || jsonb_build_object('exception_basis', strip(p ->> 'exception_basis'), 'nsx_rule', nullif(p ->> 'nsx_rule', ''), 'mfr_lot_rule', nullif(p ->> 'mfr_lot_rule', ''), 'lot_eval_mode', nullif(p ->> 'lot_eval_mode', ''));
  else
    if v_mode is null or v_mode not in ('NORMAL', 'TIGHTENED', 'REDUCED') then errs := errs || '{"inspection_mode": "Hãy chọn chế độ kiểm tra."}'; end if;
    if length(strip(p ->> 'source_version')) > 200 then errs := errs || '{"source_version": "Tối đa 200 ký tự."}'; end if;
    d := d || jsonb_build_object('handling', strip(p ->> 'handling'), 'source_version', squash(p ->> 'source_version'), 'inspection_mode', v_mode);
  end if;
end $$;
create function qaf.refuse_fields(errs jsonb) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin if errs <> '{}' then perform refuse('Chưa lưu: còn ' || (select count(*) from jsonb_object_keys(errs)) || ' ô cần sửa.', 'FIELDS', errs); end if; end $$;

-- ---------------------------------------------------------------- Doc hai bang AQL
create function qaf.cell_text(c qaf.sampling_aql_cell) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when c.not_applicable then 'N/A' when c.use_letter_id is not null then '→' || (select letter from sampling_code_letter where id = c.use_letter_id) when c.ac is null then '' else c.ac || '/' || c.re end $$;
-- Doc nhu nguoi doc: tu ma da chon, theo chi dan chuyen ma den khi gap o Ac/Re. Khong doan gi.
create function qaf.aql_lookup(p_version bigint, p_letter text, p_aql numeric, out letter text, out aql numeric, out use_letter text, out n integer, out ac integer, out re integer, out path text[], out error text)
language plpgsql stable set search_path to qaf, pg_temp as $$
declare s sampling_code_letter; c sampling_aql_cell;
begin
  letter := p_letter; aql := p_aql; path := '{}'; error := '';
  if coalesce(p_letter, '') = '' or p_aql is null or not exists (select 1 from sampling_standard_version v where v.id = p_version and v.structure = 'CODE_LETTER') then error := 'Chưa chọn đủ bộ bảng AQL, mã cỡ mẫu và mức AQL.'; return; end if;
  select * into s from sampling_code_letter x where x.ss_version_id = p_version and x.letter = p_letter;
  if s.id is null then error := format('Bộ bảng %s không có mã %s.', plan_label(p_version), p_letter); return; end if;
  loop
    if s.letter = any(path) then error := 'Chỉ dẫn chuyển dòng tạo vòng lặp: ' || array_to_string(path || s.letter::text, ' → ') || '.'; return; end if;
    path := path || s.letter::text;
    select * into c from sampling_aql_cell x where x.code_letter_id = s.id and x.aql = p_aql;
    if c.not_applicable then error := format('Bảng AQL ghi ô mã %s × AQL %s là không áp dụng (N/A): không có kế hoạch lấy mẫu.', s.letter, num(p_aql)); return; end if;
    if c.id is null or c.ac is null and c.use_letter_id is null then error := format('Bảng AQL không có dữ liệu ở ô mã %s × AQL %s.', s.letter, num(p_aql)); return; end if;
    if c.use_letter_id is null then use_letter := s.letter; n := s.sample_n; ac := c.ac; re := c.re; return; end if;
    select * into s from sampling_code_letter x where x.id = c.use_letter_id;
  end loop;
end $$;
-- Can cu tra bang luu kem chi tieu
create function qaf.aql_basis(p_version bigint, p_letter text, p_aql numeric) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('table', plan_label(p_version), 'letter', k.letter, 'aql', num(k.aql), 'use_letter', k.use_letter, 'n', k.n, 'ac', k.ac, 're', k.re, 'path', to_jsonb(k.path), 'error', k.error) from aql_lookup(p_version, p_letter, p_aql) k $$;
-- Moi o: chu trong o va ket qua tra
create function qaf.aql_matrix(p_version bigint) returns table (row_no bigint, letter text, sample_n integer, aql numeric, cell_id bigint, ac integer, re integer, moves boolean, na boolean, txt text, k_letter text, k_n integer, k_ac integer, k_re integer, k_error text)
language sql stable set search_path to qaf, pg_temp as $$
  select l.no, l.letter::text, l.sample_n, a.aql, c.id, c.ac, c.re, c.use_letter_id is not null, coalesce(c.not_applicable, false), coalesce(cell_text(c), ''), k.use_letter, k.n, k.ac, k.re, k.error
    from (select x.*, row_number() over (order by x.display_order, x.id) as no from sampling_code_letter x where x.ss_version_id = p_version) l cross join (select distinct x.aql from sampling_aql_cell x where x.ss_version_id = p_version) a
    left join sampling_aql_cell c on c.code_letter_id = l.id and c.aql = a.aql cross join lateral aql_lookup(p_version, l.letter::text, a.aql) k order by l.no, a.aql $$;

create function qaf.mark_text(m qaf.sampling_source_mark) returns text language sql stable set search_path to qaf, pg_temp as $$
  select case when m.letter is null then m.note else format('Mã %s × AQL %s: bảng hiển thị ghi %s, sheet tra ghi %s, bộ này đang dùng %s. %s', m.letter, num(m.aql), coalesce(nullif(m.shown_text, ''), '?'), coalesce(nullif(m.lookup_text, ''), '?'), coalesce(nullif(m.used_text, ''), '?'), m.note) end $$;
-- Dau chua xac minh cua phien ban khac ma ban nay lap lai dung noi dung do: ban sao cung chua xac minh nhu ban mau (QD152, QD270).
create function qaf.near_marks(v qaf.sampling_standard_version) returns setof qaf.sampling_source_mark language sql stable set search_path to qaf, pg_temp as $$
  select m from sampling_source_mark m join sampling_standard_version o on o.id = m.ss_version_id where o.sampling_standard_id = v.sampling_standard_id and o.id <> v.id and (is_real() or o.status <> 'RETIRED') $$;
create function qaf.carried_marks(v qaf.sampling_standard_version) returns setof qaf.sampling_source_mark language sql stable set search_path to qaf, pg_temp as $$
  select (z.last).* from (
    select (array_agg(m order by m.id desc))[1] as last, min(m.id) as first from near_marks(v) m join sampling_standard_version o on o.id = m.ss_version_id
     where o.source_reference = v.source_reference and coalesce(o.source_version, '') = coalesce(v.source_version, '')
       and not exists (select 1 from sampling_source_mark h where h.ss_version_id = v.id and h.letter is not distinct from m.letter and h.aql is not distinct from m.aql and h.note = m.note)
       and (m.letter is null or exists (select 1 from sampling_aql_cell c join sampling_code_letter l on l.id = c.code_letter_id where c.ss_version_id = v.id and l.letter = m.letter and c.aql = m.aql and cell_text(c) = coalesce(m.used_text, '')))
     group by m.letter, m.aql, m.note) z order by z.first $$;
create function qaf.other_source(v qaf.sampling_standard_version) returns text[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select plan_label(m.ss_version_id) from near_marks(v) m join sampling_standard_version o on o.id = m.ss_version_id where o.source_reference <> v.source_reference or coalesce(o.source_version, '') <> coalesce(v.source_version, '') group by m.ss_version_id order by min(m.id)) $$;

create function qaf.plan_check(v qaf.sampling_standard_version, out problems text[], out warnings text[]) language plpgsql stable set search_path to qaf, pg_temp as $$
declare n_letters integer; n_levels integer; e text[]; loops text[]; k record; m sampling_source_mark; o text[];
begin
  problems := '{}'; warnings := '{}';
  if v.structure <> 'CODE_LETTER' then problems := array[old_plan()]; return; end if;
  select count(*) into n_letters from sampling_code_letter where ss_version_id = v.id;
  select count(distinct aql) into n_levels from sampling_aql_cell where ss_version_id = v.id;
  if n_letters = 0 then problems := problems || 'Bảng 1 chưa có mã cỡ mẫu nào.'::text; end if;
  if n_levels = 0 then problems := problems || 'Bảng 2 chưa có mức AQL nào.'::text; end if;
  if n_letters > 0 and n_levels > 0 then
    for k in with x as (select * from aql_matrix(v.id))
      select array(select x.letter || ' × ' || num(x.aql) from x where x.txt = '' order by x.row_no, x.aql) as empty, exists (select 1 from x where x.ac is not null) as some,
        array(select b.t from x cross join lateral (values (1, case when x.re <> x.ac + 1 then format('Ô %s × %s: kế hoạch một lần cần Re = Ac + 1.', x.letter, num(x.aql)) end), (2, case when x.ac >= x.sample_n then format('Ô %s × %s: Ac phải nhỏ hơn %s mẫu.', x.letter, num(x.aql), x.sample_n) end)) b(i, t) where b.t is not null order by x.row_no, x.aql, b.i) as bad,
        array(select format('Ô %s × %s, chuyển mã không hợp lệ: %s', x.letter, num(x.aql), x.k_error) from x where x.moves and x.k_error <> '' order by x.row_no, x.aql limit 8) as loops loop
      if cardinality(k.empty) > 0 then problems := problems || (format('Bảng 2 còn %s ô chưa có dữ liệu: ', cardinality(k.empty)) || array_to_string(k.empty[1:8], '; ') || case when cardinality(k.empty) > 8 then ' …' else '' end || '.'); end if;
      if not k.some then problems := problems || 'Bảng 2 chưa có ô Ac/Re nào.'::text; end if;
      problems := problems || k.bad || k.loops;
    end loop;
    if exists (select 1 from (select sample_n, lag(sample_n) over (order by display_order, id) as was from sampling_code_letter where ss_version_id = v.id) z where z.sample_n <= z.was) then warnings := warnings || 'Số mẫu ở Bảng 1 không tăng dần theo thứ tự mã. Hãy kiểm tra lại nguồn.'::text; end if;
    if strip(v.source_version) is null then warnings := warnings || 'Chưa ghi phiên bản của tài liệu nguồn.'::text; end if;
    for m in select * from carried_marks(v) loop warnings := warnings || format('Chưa xác minh với nguồn, giống %s: %s Khi phát hành, dấu này được ghi cho cả bản mới.', plan_label(m.ss_version_id), mark_text(m)); end loop;
    o := other_source(v);
    if cardinality(o) > 0 then warnings := warnings || (array_to_string(o, ', ') || ' có nội dung chưa xác minh. Bản này ghi nguồn khác nên các dấu đó không chuyển sang: hãy đối chiếu cả hai bảng với nguồn mới trước khi phát hành.'); end if;
  end if;
  if is_real() then                                          -- REAL: chi phat hanh khi nguon da ghi ro va khong con dau chua xac minh
    if starts_with(upper(strip(v.source_reference)), 'CHƯA XÁC MINH') then problems := problems || 'Tài liệu nguồn chưa được xác minh. Hãy ghi tên và số của tài liệu đã đối chiếu.'::text; end if;
    if strip(v.source_version) is null then problems := problems || 'Chưa ghi phiên bản của tài liệu nguồn.'::text; end if;
    problems := problems || array(select 'Chưa xác minh với nguồn: ' || z.t from (select mark_text(h) as t, 1 as g, h.id from sampling_source_mark h where h.ss_version_id = v.id union all select mark_text(c), 2, c.id from carried_marks(v) c) z group by z.t order by min(z.g), min(z.id));
  end if;
end $$;

-- Tieu chuan da phat hanh con lam viec voi ke hoach nay (ke ca ban bat dau sau)
create function qaf.standards_with(p_plan bigint) returns bigint[] language sql stable set search_path to qaf, pg_temp as $$
  select array(select v.id from standard_set_version v join standard_set s on s.id = v.standard_set_id where v.status = 'APPROVED' and (v.valid_to is null or v.valid_to >= today()) and exists (select 1 from standard_line l where l.version_id = v.id and l.sampling_standard_version_id = p_plan) order by s.code, v.id) $$;
create function qaf.old_kind(p_set bigint) returns boolean language sql stable set search_path to qaf, pg_temp as $$
  select s.method = 'SM01' or not exists (select 1 from sampling_standard_version v where v.sampling_standard_id = s.id and v.structure = 'CODE_LETTER') from sampling_standard s where s.id = p_set $$;

-- ---------------------------------------------------------------- Cach lay mau va gioi han cua chi tieu, bang chu
create function qaf.accept_text(p_rule text, p_ac integer, p_re integer) returns text language sql immutable set search_path to '' as $$ select case when p_rule = 'ALL' then 'tất cả mẫu phải đạt' else format('Ac %s / Re %s', coalesce(p_ac::text, '?'), coalesce(p_re::text, '?')) end $$;
create function qaf.plan_words(p qaf.sampling_plan) returns text language sql immutable set search_path to qaf, pg_temp as $$
  select p.sample_n || ' mẫu' || case when p.code_letter is null then '' when p.chosen <> p.code_letter then format(' · mã %s → áp dụng mã %s', p.chosen, p.code_letter) else ' · mã ' || p.code_letter end || coalesce(' · AQL ' || num(p.aql), '') || ' · ' || accept_text(p.rule, p.ac, p.re) $$;
create function qaf.unit_name(p_uom bigint) returns text language sql stable set search_path to qaf, pg_temp as $$ select coalesce(nullif(attrs ->> 'symbol', ''), name) from master_item where id = p_uom $$;
create function qaf.sample_unit_text(l qaf.standard_line) returns text language sql stable set search_path to qaf, pg_temp as $$
  select nullif(concat_ws(' · ', (select name from master_item where id = l.sample_uom_id), case when l.sample_amount is not null then format('mỗi mẫu %s %s', num(l.sample_amount), unit_name(l.sample_amount_uom_id)) end), '') $$;
create function qaf.sampling_text(l qaf.standard_line) returns text language plpgsql stable set search_path to qaf, pg_temp as $$
declare v sampling_standard_version; e sampling_plan_entry; k jsonb := coalesce(l.sampling_lookup, '{}');
begin
  if l.sampling_method = 'NONE' then return case when l.condition_type = 'CONDITION_LOT' then 'Không lấy mẫu (mức lô)' else 'Chưa khai báo phương thức lấy mẫu' end; end if;
  select * into v from sampling_standard_version where id = l.sampling_standard_version_id;
  if l.sampling_method = 'SM01' then
    if l.accept_rule is not null then return format('Cố định %s mẫu · %s', l.fixed_n, accept_text(l.accept_rule, l.fixed_ac, l.fixed_re)); end if;
    if v.id is null then return format('Cố định n=%s, Ac=%s (khai báo tại dòng, dạng cũ)', l.fixed_n, l.fixed_ac); end if;
    select * into e from sampling_plan_entry where ss_version_id = v.id order by inspection_level, severity, aql, lot_min limit 1;
    return plan_label(v.id) || ' · cố định ' || case when e.id is null then '(chưa có số mẫu)' else format('n=%s, Ac=%s, Re=%s', e.sample_n, e.ac, e.re) end;
  end if;
  if v.id is null or v.structure = 'CODE_LETTER' then
    if v.id is null or coalesce(l.code_letter, '') = '' or l.aql is null then return 'AQL một lần · chưa chọn đủ bộ bảng, mã cỡ mẫu và mức AQL'; end if;
    return format('%s · mã %s%s · AQL %s', plan_label(v.id), l.code_letter, case when k ->> 'use_letter' <> l.code_letter then format(' (chuyển sang mã %s)', k ->> 'use_letter') else '' end, num(l.aql))
      || case when (k ->> 'n')::integer > 0 then format(' · %s mẫu · Ac %s / Re %s', k ->> 'n', k ->> 'ac', k ->> 're') else ' · chưa tra được' end;
  end if;
  return format('%s · AQL %s · mức %s · %s', plan_label(v.id), coalesce(num(l.aql), '?'), l.inspection_level, severity_name(l.severity));
end $$;

-- ---------------------------------------------------------------- Danh sach
create function qaf.version_words(v qaf.standard_set_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('id', v.id, 'code', s.code, 'name', s.name, 'version', v.version_label, 'from', v.valid_from, 'to', v.valid_to, 'status', v.status, 'status_name', sv_name(v.status), 'period', period_text(v.status, v.valid_from, v.valid_to)) from standard_set s where s.id = v.standard_set_id $$;

create function public.qaf_sampling_list(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_samplingstandard'); q text := strip(p ->> 'q'); v_show text := std_show(p); v_page integer := greatest(coalesce((p ->> 'page')::integer, 1), 1); ids bigint[]; j jsonb; h integer; f jsonb;
begin
  with a as (select v, s, old_kind(s.id) as old from sampling_standard s join sampling_standard_version v on v.sampling_standard_id = s.id where q is null or has(s.code, q) or has_plain(s.name, q)),
  b as (select a.*, not a.old and in_use((a.v).status, (a.v).valid_to) as now from a)
  select count(*) filter (where v_show = '' and not b.now), coalesce(jsonb_agg(jsonb_build_object('id', (b.v).id, 'set', (b.s).id, 'code', (b.s).code, 'name', (b.s).name, 'version', (b.v).version_label, 'from', (b.v).valid_from, 'to', (b.v).valid_to, 'status', (b.v).status, 'status_name', sv_name((b.v).status),
      'ended', (b.v).status = 'APPROVED' and coalesce((b.v).valid_to < today(), false), 'source', (b.v).source_reference, 'source_version', (b.v).source_version, 'old', b.old,
      'left', case when b.old then (select coalesce(jsonb_agg(version_label(x.x) order by x.n), '[]') from unnest(standards_with((b.v).id)) with ordinality x(x, n)) else '[]' end,
      'todo', case when b.old then 0 else (select count(*) from sampling_source_mark m where m.ss_version_id = (b.v).id) + case when (b.v).status in ('DRAFT', 'REVIEW') then (select count(*) from carried_marks(b.v)) else 0 end end,
      'next', not b.old and has_perm(u, 'standards.add_samplingstandardversion') and not exists (select 1 from sampling_standard_version o where o.sampling_standard_id = (b.s).id and (o.id > (b.v).id or o.status in ('DRAFT', 'REVIEW')))
      ) order by (b.s).code, (b.v).id desc) filter (where v_show = 'all' or v_show = '' and b.now or v_show = 'history' and not b.now), '[]') into h, j from b;
  if has_perm(u, 'standards.view_standardset') then       -- SM01: doc o noi khai bao, tuc la chi tieu cua tieu chuan
    select array_agg(v.id order by s.code, v.id desc) into ids from standard_set_version v join standard_set s on s.id = v.standard_set_id
     where exists (select 1 from standard_line l where l.version_id = v.id and l.sampling_method = 'SM01') and (v_show = 'all' or (v_show = '') = in_use(v.status, v.valid_to))
       and (q is null or has(s.code, q) or has_plain(s.name, q) or exists (select 1 from standard_line l join master_item m on m.id = l.indicator_id where l.version_id = v.id and l.sampling_method = 'SM01' and has_plain(m.name, q)));
    f := jsonb_build_object('total', coalesce(cardinality(ids), 0), 'page', v_page, 'limit', 20, 'lines', (select count(*) from standard_line where sampling_method = 'SM01' and version_id = any(ids)),
      'rows', (select coalesce(jsonb_agg(version_words(v) || jsonb_build_object('lines', (select jsonb_agg(jsonb_build_object('id', l.id, 'name', m.name, 'text', sampling_text(l)) order by l.display_order, l.id) from standard_line l join master_item m on m.id = l.indicator_id where l.version_id = v.id and l.sampling_method = 'SM01')) order by x.n), '[]')
        from unnest(ids[(v_page - 1) * 20 + 1 : v_page * 20]) with ordinality x(id, n) join standard_set_version v on v.id = x.id));
  end if;
  return jsonb_build_object('show', v_show, 'rows', j, 'hidden', h, 'fixed', f, 'can_add', has_perm(u, 'standards.add_samplingstandard'), 'real', is_real());
end $$;

-- ---------------------------------------------------------------- Mot phien ban
create function qaf.links_to(p_ids bigint[]) returns jsonb language sql stable set search_path to qaf, pg_temp as $$ select coalesce(jsonb_agg(jsonb_build_array(x.x, version_label(x.x)) order by x.n), '[]') from unnest(p_ids) with ordinality x(x, n) $$;
create function public.qaf_sampling(p_id bigint) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_samplingstandard'); v sampling_standard_version; s sampling_standard; c record; w boolean := has_perm(u, 'standards.change_samplingstandardversion'); a boolean := has_perm(u, 'standards.approve_standard'); v_open boolean; mine boolean; clean boolean; v_left bigint[]; two boolean;
begin
  select * into v from sampling_standard_version where id = p_id;
  if v.id is null then perform refuse('Không tìm thấy phiên bản lấy mẫu này.', 'NOT_FOUND'); end if;
  select * into s from sampling_standard where id = v.sampling_standard_id;
  two := v.structure = 'CODE_LETTER'; v_open := v.status in ('DRAFT', 'REVIEW'); mine := v.contributors @> to_jsonb(u) or v.created_by = u; v_left := standards_with(v.id);
  if v_open then select * into c from plan_check(v); else select '{}'::text[] as problems, '{}'::text[] as warnings into c; end if;
  clean := cardinality(c.problems) = 0;
  return jsonb_build_object('id', v.id, 'set', s.id, 'code', s.code, 'name', s.name, 'version', v.version_label, 'label', plan_label(v.id), 'method', s.method, 'two', two, 'status', v.status, 'status_name', sv_name(v.status), 'from', v.valid_from, 'to', v.valid_to, 'source', v.source_reference, 'source_version', v.source_version,
      'handling', v.handling, 'note', v.note, 'mode', severity_name(v.inspection_mode), 'row_version', v.row_version, 'author', username(v.created_by), 'approver', username(v.approved_by), 'approved_at', v.approved_at, 'problems', to_jsonb(c.problems), 'warnings', to_jsonb(c.warnings), 'open', v_open, 'left', links_to(v_left),
      'used', links_to(array(select x.id from standard_set_version x join standard_set t on t.id = x.standard_set_id where x.id <> all(v_left) and exists (select 1 from standard_line l where l.version_id = x.id and l.sampling_standard_version_id = v.id) order by t.code, x.id)),
      'versions', (select jsonb_agg(jsonb_build_object('id', x.id, 'version', x.version_label, 'from', x.valid_from, 'to', x.valid_to, 'status', x.status, 'status_name', sv_name(x.status), 'author', username(x.created_by), 'approver', username(x.approved_by)) order by x.id desc) from sampling_standard_version x where x.sampling_standard_id = s.id),
      'can', jsonb_build_object('edit', two and w and v.status = 'DRAFT', 'submit', two and w and v.status = 'DRAFT' and clean, 'approve', two and a and v.status = 'REVIEW' and not mine and clean, 'self_block', two and a and v.status = 'REVIEW' and mine, 'return', v.status = 'REVIEW' and (a or w), 'end', v.status = 'APPROVED' and a, 'retire', v.status = 'DRAFT' and (a or w),
        'mark', two and (a or w), 'clone', two and has_perm(u, 'standards.add_samplingstandardversion') and not exists (select 1 from sampling_standard_version x where x.sampling_standard_id = s.id and x.status in ('DRAFT', 'REVIEW'))),
      'history', std_history(array['sampling_standard_version', 'sampling_tables', 'sampling_source_mark', 'sampling_plan_entry'], array[plan_label(v.id)]))
    || case when two then jsonb_build_object(
      'marks', (select coalesce(jsonb_agg(jsonb_build_object('text', mark_text(m), 'at', m.created_at, 'user', username(m.created_by), 'letter', m.letter, 'aql', num(m.aql)) order by m.id), '[]') from sampling_source_mark m where m.ss_version_id = v.id),
      'letters', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'letter', l.letter, 'n', l.sample_n, 'order', l.display_order, 'note', l.note) order by l.display_order, l.id), '[]') from sampling_code_letter l where l.ss_version_id = v.id),
      'levels', (select coalesce(jsonb_agg(num(z.aql) order by z.aql), '[]') from (select distinct aql from sampling_aql_cell where ss_version_id = v.id) z),
      'cells', (select coalesce(jsonb_agg(z.r order by z.row_no), '[]') from (select x.row_no, jsonb_agg(jsonb_build_object('id', x.cell_id, 'text', x.txt, 'na', x.na, 'moves', x.moves, 'use', x.k_letter, 'n', x.k_n, 'ac', x.k_ac, 're', x.k_re, 'error', nullif(x.k_error, '')) order by x.aql) as r from aql_matrix(v.id) x group by x.row_no) z),
      'facts', (select jsonb_build_object('letters', a.l, 'levels', a.q, 'cells', a.l * a.q, 'value', b.v, 'arrow', b.m, 'na', b.n, 'empty', a.l * a.q - b.v - b.m - b.n) from (select (select count(*) from sampling_code_letter where ss_version_id = v.id) as l, (select count(distinct aql) from sampling_aql_cell where ss_version_id = v.id) as q) a,
        (select count(*) filter (where x.ac is not null) as v, count(*) filter (where x.ac is null and x.use_letter_id is not null) as m, count(*) filter (where x.ac is null and x.use_letter_id is null and x.not_applicable) as n from sampling_aql_cell x where x.ss_version_id = v.id) b))
    else jsonb_build_object(
      'entries', (select coalesce(jsonb_agg(jsonb_build_object('level', e.inspection_level, 'severity', severity_name(e.severity), 'min', num(e.lot_min), 'max', num(e.lot_max), 'letter', e.code_letter, 'n', e.sample_n, 'aql', num(e.aql), 'ac', e.ac, 're', e.re) order by e.inspection_level, e.severity, e.aql, e.lot_min), '[]') from sampling_plan_entry e where e.ss_version_id = v.id),
      'gaps', (select coalesce(jsonb_agg(format('Mức %s · %s · AQL %s: thiếu cỡ lô từ %s đến %s.', z.inspection_level, z.severity, coalesce(num(z.aql), '?'), coalesce(num(z.was), '?'), num(z.lot_min)) order by z.inspection_level, z.severity, z.aql, z.lot_min), '[]')
        from (select e.*, lag(e.lot_max) over w as was, row_number() over w as n from sampling_plan_entry e where e.ss_version_id = v.id window w as (partition by e.inspection_level, e.severity, e.aql order by e.lot_min)) z where z.n > 1 and (z.was is null or z.lot_min - z.was > 1))) end;
end $$;

create function public.qaf_sampling_lookup(p_id bigint, p_letter text, p_aql text) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('standards.view_samplingstandard'); a text := replace(strip(p_aql), ',', '.');
begin
  return aql_basis(p_id, upper(strip(p_letter)), case when a ~ '^[0-9]{1,3}(\.[0-9]{1,3})?$' then nullif(a::numeric, 0) end);
end $$;

-- ---------------------------------------------------------------- Tao, sua thong tin
create function qaf.next_label(p_labels text[]) returns text language plpgsql immutable set search_path to '' as $$
declare n integer := coalesce(cardinality(p_labels), 0) + 1;
begin while 'V' || n = any(p_labels) loop n := n + 1; end loop; return 'V' || n; end $$;
create function qaf.plan_facts(v qaf.sampling_standard_version) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select jsonb_build_object('version', v.version_label, 'valid_from', v.valid_from, 'valid_to', v.valid_to, 'source', v.source_reference, 'handling', v.handling, 'note', v.note, 'source_version', v.source_version, 'mode', v.inspection_mode) $$;
create function qaf.nameable(p_set bigint) returns boolean language sql stable set search_path to qaf, pg_temp as $$ select not exists (select 1 from sampling_standard_version where sampling_standard_id = p_set and status in ('APPROVED', 'SUPERSEDED')) $$;
-- Ban mau cua phien ban moi: ban nguoi dung chon, khong thi ban moi nhat chua ngung su dung.
create function qaf.plan_source(p_set bigint, p_clone text) returns qaf.sampling_standard_version language sql stable set search_path to qaf, pg_temp as $$
  select v from sampling_standard_version v where v.sampling_standard_id = p_set and (v.id::text = p_clone or v.status <> 'RETIRED') order by v.id::text = coalesce(p_clone, '') desc, v.id desc limit 1 $$;

-- p: {} bo moi; {set, clone} phien ban moi; {id} sua ban Nhap
create function public.qaf_sampling_form(p jsonb) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer; v sampling_standard_version; s sampling_standard;
begin
  if p ? 'id' then
    u := need('standards.change_samplingstandardversion');
    select * into v from sampling_standard_version where id = (p ->> 'id')::bigint;
    if v.id is null then perform refuse('Không tìm thấy phiên bản lấy mẫu này.', 'NOT_FOUND'); end if;
    if v.structure <> 'CODE_LETTER' then perform refuse(old_plan()); end if;
    if v.status <> 'DRAFT' then perform refuse('Chỉ sửa được phiên bản Nháp.', 'STALE'); end if;
    select * into s from sampling_standard where id = v.sampling_standard_id;
    return jsonb_build_object('id', v.id, 'title', 'Thông tin ' || plan_label(v.id), 'row_version', v.row_version, 'named', nameable(s.id), 'values', jsonb_build_object('name', s.name, 'version_label', v.version_label, 'valid_from', v.valid_from, 'valid_to', v.valid_to, 'source_reference', v.source_reference, 'source_version', v.source_version, 'inspection_mode', v.inspection_mode, 'handling', v.handling, 'note', v.note));
  elsif p ? 'set' then
    u := need('standards.add_samplingstandardversion');
    select * into s from sampling_standard where id = (p ->> 'set')::bigint;
    if s.id is null then perform refuse('Không tìm thấy bộ bảng này.', 'NOT_FOUND'); end if;
    v := plan_source(s.id, p ->> 'clone');
    if v.id is null or v.structure <> 'CODE_LETTER' then perform refuse(old_plan()); end if;
    return jsonb_build_object('set', s.id, 'clone', v.id, 'title', format('Phiên bản mới của %s (sao chép từ %s)', s.code, v.version_label), 'named', false, 'values', jsonb_build_object('version_label', next_label(array(select x.version_label::text from sampling_standard_version x where x.sampling_standard_id = s.id)), 'valid_from', today(), 'source_reference', v.source_reference, 'source_version', v.source_version, 'inspection_mode', v.inspection_mode, 'handling', v.handling));
  end if;
  u := need('standards.add_samplingstandard');
  return jsonb_build_object('title', 'Tạo bộ bảng AQL (SM02, kế hoạch đơn)', 'named', true, 'values', jsonb_build_object('version_label', 'V1', 'valid_from', today(), 'inspection_mode', 'NORMAL'));
end $$;

create function public.qaf_sampling_save(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer; i record; v sampling_standard_version; src sampling_standard_version; s sampling_standard; d jsonb; errs jsonb; was jsonb; x jsonb; v_name text := squash(p ->> 'name'); v_new boolean := not p ? 'id' and not p ? 'set'; k text;
begin
  me := need(case when p ? 'id' then 'standards.change_samplingstandardversion' when p ? 'set' then 'standards.add_samplingstandardversion' else 'standards.add_samplingstandard' end);
  if v_new then perform wants(has_perm(me, 'standards.add_samplingstandardversion')); end if;
  perform need_core();
  perform 1 from core_head for update;
  select * into i from version_input(p, false); d := i.d; errs := i.errs;
  if p ? 'id' then
    select * into v from sampling_standard_version where id = (p ->> 'id')::bigint for update;
    if v.id is null then perform refuse('Không tìm thấy phiên bản lấy mẫu này.', 'NOT_FOUND'); end if;
    select * into s from sampling_standard where id = v.sampling_standard_id;
  end if;
  if p ? 'set' then
    select * into s from sampling_standard where id = (p ->> 'set')::bigint;
    if s.id is null then perform refuse('Không tìm thấy bộ bảng này.', 'NOT_FOUND'); end if;
    src := plan_source(s.id, p ->> 'clone');
    if s.method <> 'SM02' or src.id is null or src.structure <> 'CODE_LETTER' then perform refuse(old_plan()); end if;
  end if;
  if v_new or p ? 'id' and nameable(s.id) then
    if v_name is null then errs := errs || '{"name": "Bắt buộc nhập."}'; elsif length(v_name) > 300 then errs := errs || '{"name": "Tối đa 300 ký tự."}'; end if;
  end if;
  perform refuse_fields(errs);
  if p ? 'id' then
    if v.structure <> 'CODE_LETTER' then perform refuse(old_plan()); end if;
    perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
    was := plan_facts(v);
    if v_name is not null and v_name <> s.name then
      if not nameable(s.id) then perform refuse('Bộ bảng đã có phiên bản phát hành nên không đổi tên được.'); end if;
      perform audit(me, 'UPDATE', 'sampling_standard', s.code, jsonb_build_object('name', s.name), jsonb_build_object('name', v_name));
      update sampling_standard set name = v_name where id = s.id;
    end if;
    update sampling_standard_version set version_label = d ->> 'version_label', valid_from = (d ->> 'valid_from')::date, valid_to = (d ->> 'valid_to')::date, source_reference = d ->> 'source_reference', handling = d ->> 'handling', note = d ->> 'note', source_version = d ->> 'source_version', inspection_mode = d ->> 'inspection_mode',
      contributors = case when contributors @> to_jsonb(me) then contributors else contributors || to_jsonb(me) end, row_version = row_version + 1 where id = v.id returning * into v;
    x := changed(was, plan_facts(v));
    perform audit(me, 'UPDATE', 'sampling_standard_version', plan_label(v.id), x -> 0, x -> 1);
    return jsonb_build_object('id', v.id, 'label', plan_label(v.id), 'text', 'Đã lưu.');
  end if;
  if v_new then
    insert into sampling_standard (code, name, method, created_by) values (new_code('SMP'), v_name, 'SM02', me) returning * into s;
    perform audit(me, 'CREATE', 'sampling_standard', s.code, null, jsonb_build_object('name', s.name, 'method', s.method));
  else
    if exists (select 1 from sampling_standard_version where sampling_standard_id = s.id and status in ('DRAFT', 'REVIEW')) then perform refuse('Kế hoạch này đang có phiên bản chưa phát hành. Hãy hoàn tất phiên bản đó trước.'); end if;
  end if;
  insert into sampling_standard_version (sampling_standard_id, version_label, valid_from, valid_to, source_reference, handling, note, contributors, created_by, structure, source_version, inspection_mode)
    values (s.id, d ->> 'version_label', (d ->> 'valid_from')::date, (d ->> 'valid_to')::date, d ->> 'source_reference', d ->> 'handling', d ->> 'note', jsonb_build_array(me), me, 'CODE_LETTER', d ->> 'source_version', d ->> 'inspection_mode') returning * into v;
  if src.id is not null then
    insert into sampling_code_letter (ss_version_id, letter, sample_n, display_order, note) select v.id, l.letter, l.sample_n, l.display_order, l.note from sampling_code_letter l where l.ss_version_id = src.id order by l.display_order, l.id;
    insert into sampling_aql_cell (ss_version_id, code_letter_id, aql, ac, re, not_applicable, use_letter_id)
      select v.id, n.id, c.aql, c.ac, c.re, c.not_applicable, m.id from sampling_aql_cell c join sampling_code_letter l on l.id = c.code_letter_id join sampling_code_letter n on n.ss_version_id = v.id and n.letter = l.letter
        left join sampling_code_letter t on t.id = c.use_letter_id left join sampling_code_letter m on m.ss_version_id = v.id and m.letter = t.letter where c.ss_version_id = src.id order by n.display_order, n.id, c.aql;
  end if;
  perform audit(me, 'CREATE', 'sampling_standard_version', plan_label(v.id), null, plan_facts(v));
  return jsonb_build_object('id', v.id, 'label', plan_label(v.id), 'text', format('Đã tạo %s ở trạng thái Nháp.', plan_label(v.id)) || case when v_new then ' Hãy nhập Bảng 1, sau đó Bảng 2.' else '' end);
exception when unique_violation or check_violation or exclusion_violation then
  get stacked diagnostics k = constraint_name; perform db_refusal(k, sqlerrm); return null;
end $$;

-- ---------------------------------------------------------------- Sua hai bang cua ban Nhap
create function qaf.table_texts(p_version bigint) returns jsonb language sql stable set search_path to qaf, pg_temp as $$
  select coalesce((select jsonb_object_agg('mã ' || l.letter, format('%s mẫu, thứ tự %s', l.sample_n, l.display_order) || coalesce(', ' || nullif(l.note, ''), '')) from sampling_code_letter l where l.ss_version_id = p_version), '{}')
    || coalesce((select jsonb_object_agg(l.letter || ' × ' || num(c.aql), nullif(cell_text(c), '')) from sampling_aql_cell c join sampling_code_letter l on l.id = c.code_letter_id where c.ss_version_id = p_version), '{}') $$;
-- '0/1'; '→F' hoac 'F'; 'N/A'; trong
create function qaf.read_cell(p_version bigint, p_raw text, out ac integer, out re integer, out use_letter bigint, out na boolean, out error text) language plpgsql stable set search_path to qaf, pg_temp as $$
declare t text := replace(upper(coalesce(strip(p_raw), '')), ' ', ''); m text[];
begin
  na := false;
  if t in ('', '-', '—') then return; end if;
  if t = 'N/A' or t = 'NA' and not exists (select 1 from sampling_code_letter where ss_version_id = p_version and letter = 'NA') then na := true; return; end if;
  m := regexp_match(t, '^([0-9]{1,4})/([0-9]{1,4})$');
  if m is not null then
    if m[2]::integer <> m[1]::integer + 1 then error := format('“%s”: kế hoạch một lần cần Re = Ac + 1', p_raw); else ac := m[1]; re := m[2]; end if;
    return;
  end if;
  m := regexp_match(t, '^(?:→|->|↓|↑)?([A-Z]{1,3})$');
  if m is null then error := format('“%s”: nhập dạng Ac/Re (ví dụ 1/2), mã chuyển dòng (ví dụ →F) hoặc N/A khi nguồn ghi không áp dụng', p_raw); return; end if;
  select l.id into use_letter from sampling_code_letter l where l.ss_version_id = p_version and l.letter = m[1];
  if use_letter is null then error := format('“%s”: Bảng 1 không có mã %s', p_raw, m[1]); end if;
end $$;

-- p: {id, op: letters | add_letters | add_levels | drop_level | cells, row_version, data}. letters: {id: [so mau, thu tu, ghi chu, bo]}; cells: {id: chu}; con lai: chu
create function public.qaf_sampling_tables(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare new_ numeric[] := '{}';
  me integer := need('standards.change_samplingstandardversion'); v sampling_standard_version; was jsonb; x jsonb; errs text[] := '{}'; l sampling_code_letter; c record; r record; d jsonb := p -> 'data'; t text; m text[]; n integer; refs text; q numeric; op text := p ->> 'op';
begin
  perform need_core();
  perform 1 from core_head for update;
  select * into v from sampling_standard_version where id = (p ->> 'id')::bigint for update;
  perform still(v.status, 'DRAFT', v.row_version, p ->> 'row_version');
  if v.structure <> 'CODE_LETTER' then perform refuse(old_plan()); end if;
  was := table_texts(v.id);
  if op = 'letters' then
    for l in select * from sampling_code_letter where ss_version_id = v.id order by display_order, id loop
      x := d -> l.id::text;
      continue when jsonb_typeof(x) is distinct from 'array';
      if (x ->> 3)::boolean then
        select string_agg(distinct z.letter, ', ' order by z.letter) into refs from sampling_aql_cell y join sampling_code_letter z on z.id = y.code_letter_id where y.use_letter_id = l.id and y.code_letter_id <> l.id;
        if refs is not null then errs := errs || format('Mã %s đang được chuyển dòng tới từ %s. Hãy sửa các ô đó trước.', l.letter, refs); continue; end if;
        delete from sampling_aql_cell where code_letter_id = l.id;
        delete from sampling_code_letter where id = l.id;
        continue;
      end if;
      if coalesce(strip(x ->> 0), '') !~ '^[0-9]{1,6}$' or (x ->> 0)::integer < 1 then errs := errs || format('Mã %s: số mẫu phải là số nguyên từ 1.', l.letter); continue; end if;
      update sampling_code_letter set sample_n = (x ->> 0)::integer, note = squash(x ->> 2), display_order = case when strip(x ->> 1) ~ '^[0-9]{1,4}$' then strip(x ->> 1)::integer else display_order end where id = l.id;
    end loop;
  elsif op = 'add_letters' then
    select coalesce(max(display_order), 0) into n from sampling_code_letter where ss_version_id = v.id;
    for t in select z from regexp_split_to_table(left(coalesce(d #>> '{}', ''), 20000), E'\r\n|\n|\r') z where strip(z) is not null loop
      m := regexp_match(translate(t, chr(160), ' '), '^\s*([A-Za-z]{1,3})[\s;,:|]+([0-9]{1,6})(?:[\s;,:|]+(.*))?$');
      if m is null or m[2]::integer < 1 then errs := errs || format('“%s”: mỗi dòng gồm mã chữ và số mẫu, ví dụ E 13.', left(strip(t), 40)); continue; end if;
      if exists (select 1 from sampling_code_letter where ss_version_id = v.id and letter = upper(m[1])) then errs := errs || format('Mã %s đã có trong Bảng 1.', upper(m[1])); continue; end if;
      n := n + 1;
      insert into sampling_code_letter (ss_version_id, letter, sample_n, display_order, note) values (v.id, upper(m[1]), m[2]::integer, n, squash(m[3])) returning * into l;
      insert into sampling_aql_cell (ss_version_id, code_letter_id, aql) select v.id, l.id, z.aql from (select distinct aql from sampling_aql_cell where ss_version_id = v.id) z;
    end loop;
  elsif op = 'add_levels' then
    if not exists (select 1 from sampling_code_letter where ss_version_id = v.id) then errs := errs || 'Hãy khai báo Bảng 1 trước.'::text; end if;
    for t in select z from regexp_split_to_table(left(coalesce(d #>> '{}', ''), 20000), '[;|\s\u00a0]+') z where z <> '' loop
      if t !~ '^[0-9]{1,3}([.,][0-9]{1,3})?$' or replace(t, ',', '.')::numeric = 0 then errs := errs || format('“%s”: mức AQL phải là số lớn hơn 0, tối đa 3 chữ số thập phân.', left(t, 20)); continue; end if;
      q := replace(t, ',', '.')::numeric;
      if q = any(new_) or exists (select 1 from sampling_aql_cell where ss_version_id = v.id and aql = q) then errs := errs || format('Mức AQL %s đã có.', t); continue; end if;
      new_ := new_ || q;
      insert into sampling_aql_cell (ss_version_id, code_letter_id, aql) select v.id, z.id, q from sampling_code_letter z where z.ss_version_id = v.id;
    end loop;
  elsif op = 'drop_level' then
    t := replace(coalesce(strip(d #>> '{}'), ''), ',', '.');
    if t !~ '^[0-9]{1,3}(\.[0-9]{1,3})?$' then errs := errs || 'Hành động không hợp lệ.'::text; else delete from sampling_aql_cell where ss_version_id = v.id and aql = t::numeric; end if;
  elsif op = 'cells' then
    for c in select y.id, y.code_letter_id, y.aql, z.letter, cell_text(y) as txt from sampling_aql_cell y join sampling_code_letter z on z.id = y.code_letter_id where y.ss_version_id = v.id order by z.display_order, y.aql, z.id loop
      t := d ->> c.id::text;
      continue when t is null or upper(coalesce(strip(t), '')) = c.txt;
      select * into r from read_cell(v.id, t);
      if r.error is null and r.use_letter = c.code_letter_id then r.error := 'không chuyển dòng về chính nó'; end if;
      if r.error is not null then errs := errs || format('Ô %s × %s: %s.', c.letter, num(c.aql), r.error); continue; end if;
      update sampling_aql_cell set ac = r.ac, re = r.re, use_letter_id = r.use_letter, not_applicable = r.na where id = c.id;
    end loop;
  else errs := array['Hành động không hợp lệ.'];
  end if;
  perform refuse_all(errs[1:12]);
  x := changed(was, table_texts(v.id));
  if x -> 1 <> '{}' then
    update sampling_standard_version set contributors = case when contributors @> to_jsonb(me) then contributors else contributors || to_jsonb(me) end, row_version = row_version + 1 where id = v.id;
    perform audit(me, 'UPDATE', 'sampling_tables', plan_label(v.id), x -> 0, x -> 1);
  end if;
  return jsonb_build_object('id', v.id, 'changed', (select count(*) from jsonb_object_keys(x -> 1)));
end $$;

-- Danh dau o xung dot hoac chua xac minh: chi them, ke ca voi ban da phat hanh; bang khong doi.
create function public.qaf_sampling_mark(p jsonb) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare me integer := need('standards.view_samplingstandard'); v sampling_standard_version; c record; m sampling_source_mark; v_letter text := upper(strip(p ->> 'letter')); v_note text := squash(p ->> 'note'); a text := squash(p ->> 'shown_text'); b text := squash(p ->> 'lookup_text');
begin
  perform wants(has_perm(me, 'standards.change_samplingstandardversion') or has_perm(me, 'standards.approve_standard'));
  perform need_core();
  if v_note is null then perform refuse('Hãy ghi nội dung chưa xác minh hoặc xung đột.'); end if;
  perform 1 from core_head for update;
  select * into v from sampling_standard_version where id = (p ->> 'id')::bigint for update;
  if v.id is null then perform refuse('Không tìm thấy phiên bản lấy mẫu này.', 'NOT_FOUND'); end if;
  if v_letter is not null then
    select y.aql, cell_text(y) as txt into c from sampling_aql_cell y join sampling_code_letter z on z.id = y.code_letter_id where y.ss_version_id = v.id and z.letter = v_letter and num(y.aql) = replace(strip(p ->> 'aql'), ',', '.');
    if not found then perform refuse('Bảng không có ô này. Hãy chọn đúng mã và mức AQL.'); end if;
    if length(a) > 20 or length(b) > 20 then perform refuse('Giá trị của bảng hiển thị và sheet tra: tối đa 20 ký tự.'); end if;
    insert into sampling_source_mark (ss_version_id, letter, aql, used_text, shown_text, lookup_text, note, created_by) values (v.id, v_letter, c.aql, nullif(c.txt, ''), a, b, v_note, me) returning * into m;
  else
    insert into sampling_source_mark (ss_version_id, note, created_by) values (v.id, v_note, me) returning * into m;
  end if;
  perform audit(me, 'CREATE', 'sampling_source_mark', plan_label(v.id), null, jsonb_build_object('mark', mark_text(m)));
  return jsonb_build_object('id', v.id, 'text', mark_text(m));
end $$;

revoke all on all functions in schema qaf from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['qaf_sampling_list(jsonb)', 'qaf_sampling(bigint)', 'qaf_sampling_lookup(bigint, text, text)', 'qaf_sampling_form(jsonb)', 'qaf_sampling_save(jsonb)', 'qaf_sampling_tables(jsonb)', 'qaf_sampling_mark(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;
