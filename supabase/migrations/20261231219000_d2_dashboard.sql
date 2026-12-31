-- D3-09b: Dashboard gop hai Database (WBS G08.01, G08.02). Moi Database tra so dem va tong; trang Web cong lai roi moi tinh ty le va trung binh.
-- Bo loc va cach dem giong het qaf_records, de bam vao mot con so thi ra dung bay nhieu phieu.
--   total     : so phieu, moi phieu mot lan, khong ke phieu huy
--   status    : so ban theo trang thai, khong ke ban da duoc thay the. Phieu da phe duyet dang mo lai co hai ban: APPROVED va ban dang sua
--   ket qua   : chi tinh tren ban da phe duyet; NONE la phieu cu thieu ket luan
-- p {from, to, by: received | inspection, factory, object, supplier, form}
create function public.qaf_dashboard(p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := need('iqc.view_iqcrecord'); a record; b record; v_by text := coalesce(strip(p ->> 'by'), 'received'); o jsonb;
begin
  select * into a from parse_day(p ->> 'from'); select * into b from parse_day(p ->> 'to');
  if a.error is not null or b.error is not null then perform refuse('Khoảng ngày: ' || coalesce(a.error, b.error) || '.'); end if;
  if a.d > b.d then perform refuse(format('Khoảng ngày không đúng: %s – %s.', dmy(a.d), dmy(b.d))); end if;
  if v_by not in ('received', 'inspection') or coalesce(p ->> 'factory', '') !~ '^[0-9]{0,18}$' or coalesce(p ->> 'object', '') !~ '^[0-9]{0,18}$' or coalesce(p ->> 'supplier', '') !~ '^[0-9]{0,18}$' then perform refuse('Điều kiện lọc không hợp lệ.'); end if;
  with r as materialized (
    select x.id, x.record_uid, x.status, x.factory_id, x.package_id, x.supplier_org_id, x.confirm_round, x.created_at, to_char(x.d, 'YYYY-MM') as month, coalesce(c.final, 'NONE') as final
      from (select z.*, case v_by when 'inspection' then z.inspection_date else z.received_date end as d from iqc_record z) x left join iqc_conclusion c on c.record_id = x.id
     where x.data_use = data_use_now() and x.status <> 'SUPERSEDED' and not exists (select 1 from record_trash y where y.record_uid = x.record_uid)
       and (a.d is null or x.d >= a.d) and (b.d is null or x.d <= b.d)
       and (strip(p ->> 'factory') is null or x.factory_id = strip(p ->> 'factory')::bigint) and (strip(p ->> 'object') is null or x.package_id = strip(p ->> 'object')::bigint) and (strip(p ->> 'supplier') is null or x.supplier_org_id = strip(p ->> 'supplier')::bigint)
       and (strip(p ->> 'form') is null or exists (select 1 from form_version f join form g on g.id = f.form_id where f.id = x.form_version_id and g.form_code = strip(p ->> 'form')))),
  -- mot dong cho moi (chieu, gia tri): so phieu, so da phe duyet, ket qua
  k as (select z.dim, z.id, z.month, count(distinct r.record_uid) as n, count(*) filter (where r.status = 'APPROVED') as done,
      count(*) filter (where r.status = 'APPROVED' and r.final = 'ACCEPT') as ok, count(*) filter (where r.status = 'APPROVED' and r.final = 'CONDITIONAL') as cond, count(*) filter (where r.status = 'APPROVED' and r.final = 'PARTIAL') as part,
      count(*) filter (where r.status = 'APPROVED' and r.final = 'REJECT') as rej, count(*) filter (where r.status = 'APPROVED' and r.final = 'NONE') as none
    from r cross join lateral (values ('all', null::bigint, null::text), ('object', r.package_id, null), ('supplier', r.supplier_org_id, null), ('factory', r.factory_id, null), ('month', null, r.month)) z(dim, id, month)
   where r.status <> 'CANCELLED' group by 1, 2, 3),
  w as (select k.dim, jsonb_strip_nulls(jsonb_build_object('id', k.id, 'month', k.month, 'type', m.type_prefix, 'code', m.master_code, 'name', m.name)) || jsonb_build_object('n', k.n, 'done', k.done, 'ACCEPT', k.ok, 'CONDITIONAL', k.cond, 'PARTIAL', k.part, 'REJECT', k.rej, 'NONE', k.none) as j from k left join master_item m on m.id = k.id),
  -- thoi gian tu luc lap ban den luc phe duyet: tra tong va so ban
  t as (select count(*) as n, coalesce(sum(extract(epoch from q.at - r.created_at)), 0) as seconds from r cross join lateral (select max(c.confirmed_at) as at from record_confirmation c where c.record_id = r.id and c.level = 3 and c.round_no = r.confirm_round) q where r.status = 'APPROVED' and q.at is not null)
  select jsonb_build_object('status', (select coalesce(jsonb_object_agg(s.status, s.n), '{}') from (select status, count(*) as n from r group by 1) s), 'all', (select w.j from w where w.dim = 'all'), 'time', (select jsonb_build_object('n', n, 'seconds', round(seconds)) from t),
    'object', (select coalesce(jsonb_agg(w.j order by w.j ->> 'code'), '[]') from w where w.dim = 'object'), 'supplier', (select coalesce(jsonb_agg(w.j order by w.j ->> 'code'), '[]') from w where w.dim = 'supplier'), 'factory', (select coalesce(jsonb_agg(w.j order by w.j ->> 'code'), '[]') from w where w.dim = 'factory'),
    'month', (select coalesce(jsonb_agg(w.j order by w.j ->> 'month'), '[]') from w where w.dim = 'month')) into o;
  return o || jsonb_build_object('db', (select db_code from db_setting));
end $$;
revoke all on function public.qaf_dashboard(jsonb) from public, anon;
grant execute on function public.qaf_dashboard(jsonb) to authenticated;
