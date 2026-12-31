-- Goi qua API, Supabase tu choi UPDATE va DELETE khong co WHERE. Noi dung cac ham dong bo giu nguyen, chi them dieu kien.

create or replace function qaf.qaf_core_note() returns trigger language plpgsql set search_path to qaf, pg_temp set timezone to 'UTC' as $$
declare v text := current_setting('qaf.core_pkg', true); n bigint;
begin
  if tg_op = 'UPDATE' and to_jsonb(old) = to_jsonb(new) then return null; end if;
  if split_part(coalesce(v, ''), ':', 1) = txid_current()::text then n := split_part(v, ':', 2)::bigint;
  else
    update core_head h set no = h.no + 1 where h.only_row returning h.no into n;
    perform set_config('qaf.core_pkg', txid_current() || ':' || n, true);
  end if;
  insert into core_change (no, tab, op, data) values (n, tg_table_name, case tg_op when 'DELETE' then 'D' else 'P' end, case tg_op when 'DELETE' then to_jsonb(old) else to_jsonb(new) end);
  return null;
end $$;

create or replace function qaf.sync_fail(p_kind text, p_note text, p_block boolean, p_at bigint default null) returns void language plpgsql set search_path to qaf, pg_temp as $$
begin
  -- Cung mot loi lap lai chi dem them so lan, khong ghi them dong.
  if (select error from sync_state) is distinct from p_note then insert into sync_log (kind, from_no, to_no, ok, note) select p_kind, applied, p_at, false, p_note from sync_state; end if;
  update sync_state set error = p_note, blocked = blocked or p_block, tries = tries + 1 where only_row;
end $$;

create or replace function qaf.sync_take(a jsonb) returns boolean language plpgsql set search_path to qaf, pg_temp as $$
declare s sync_state; k record; x record; t text; v_msg text; n integer; v_from bigint; bad text;
begin
  select * into s from sync_state for update;
  if a ->> 'source' is distinct from s.source::text then perform sync_fail('CHECK', 'Danh mục không đến từ DB01 đã ghép đôi. Hãy ghép đôi lại.', true); return false; end if;
  if a ->> 'schema' is distinct from core_schema() then perform sync_fail('CHECK', 'Hai Database chưa cùng phiên bản phần mềm. Sẽ thử lại.', false); return false; end if;
  update sync_state set head = (a ->> 'head')::bigint where only_row;
  if a ? 'full' then
    begin
      perform set_config('qaf.core_sync', txid_current()::text, true);
      set constraints all deferred;
      n := 0;
      foreach t in array core_tables() loop execute format('delete from qaf.%I where true', t); end loop;
      foreach t in array core_tables() loop
        for x in select v from jsonb_array_elements(a -> 'full' -> t) v loop perform core_put(t, 'P', x.v); n := n + 1; end loop;
      end loop;
      set constraints all immediate;
      if core_digest() <> a -> 'digest' then raise exception 'Nội dung sau khi chép không giống DB01'; end if;
      perform set_config('qaf.core_sync', '', true);
    exception when others then
      get stacked diagnostics v_msg = message_text;
      perform sync_fail('FULL', 'Không chép được toàn bộ danh mục: ' || v_msg, true); return false;
    end;
    insert into sync_log (kind, from_no, to_no, lines, ok) values ('FULL', s.applied, (a ->> 'head')::bigint, n, true);
    update sync_state set applied = (a ->> 'head')::bigint, compared_at = clock_timestamp(), last_ok = clock_timestamp(), error = null, blocked = false, tries = 0 where only_row;
    return false;
  end if;
  if s.applied is null then perform sync_fail('CHECK', 'Chưa chép danh mục lần đầu.', true); return false; end if;
  if (a ->> 'head')::bigint < s.applied then perform sync_fail('CHECK', format('DB01 đang ở gói %s, thấp hơn gói %s đã nhận: DB01 có thể vừa được khôi phục bản cũ. Hãy kiểm tra rồi chép lại toàn bộ.', a ->> 'head', s.applied), true); return false; end if;
  v_from := s.applied; n := 0;
  for k in select (v ->> 'no')::bigint as no, v ->> 'sha' as sha, v -> 'lines' as lines from jsonb_array_elements(a -> 'packages') with ordinality q(v, o) order by o loop
    continue when k.no <= s.applied;                                           -- goi da nhan roi: bo qua
    begin
      if k.no <> s.applied + 1 then raise exception 'thiếu gói %', s.applied + 1; end if;
      if encode(sha256(convert_to(k.lines::text, 'UTF8')), 'hex') is distinct from k.sha then raise exception 'nội dung bị sai lệch khi truyền'; end if;
      perform set_config('qaf.core_sync', txid_current()::text, true);
      set constraints all deferred;
      for x in select v from jsonb_array_elements(k.lines) with ordinality q(v, o) order by o loop perform core_put(x.v ->> 0, x.v ->> 1, x.v -> 2); n := n + 1; end loop;
      set constraints all immediate;
      perform set_config('qaf.core_sync', '', true);
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_msg := format('Gói %s không áp dụng được: %s', k.no, v_msg);
    end;
    exit when v_msg is not null;
    s.applied := k.no;
  end loop;
  if s.applied > v_from then
    insert into sync_log (kind, from_no, to_no, lines, ok) values ('PACKAGES', v_from, s.applied, n, true);
    update sync_state set applied = s.applied where only_row;
  end if;
  if v_msg is not null then perform sync_fail('PACKAGES', v_msg, true, s.applied + 1); return false; end if;
  if a ? 'digest' and s.applied = (a ->> 'head')::bigint then
    select string_agg(d.key, ', ' order by d.key) into bad from jsonb_each(core_digest()) d where d.value is distinct from a -> 'digest' -> d.key;
    update sync_state set compared_at = clock_timestamp() where only_row;
    if bad is not null then perform sync_fail('COMPARE', 'Danh mục hai Database khác nhau ở bảng: ' || bad || '. Hãy chép lại toàn bộ.', true); return false; end if;
    if s.error is not null then insert into sync_log (kind, from_no, to_no, ok, note) values ('COMPARE', s.applied, s.applied, true, 'Đã khớp trở lại'); end if;
    update sync_state set last_ok = clock_timestamp(), error = null, blocked = false, tries = 0 where only_row;
    return false;
  end if;
  -- Loi so sanh chi het khi so lai thay khop; loi khac het khi nhan duoc goi.
  update sync_state set last_ok = clock_timestamp(), error = case when s.error like 'Danh mục hai Database khác nhau%' then s.error end, blocked = coalesce(s.error like 'Danh mục hai Database khác nhau%', false), tries = 0 where only_row;
  return s.applied < (a ->> 'head')::bigint;
end $$;

create or replace function qaf.sync_run(p_full boolean default false, p_compare boolean default false) returns void language plpgsql set search_path to qaf, pg_temp as $$
declare s sync_state; a jsonb; v_msg text; more boolean := true; i integer := 0; cmp boolean;
begin
  if not pg_try_advisory_xact_lock(hashtext('qaf.core_sync')) then return; end if;   -- dang co lan khac chay
  if not exists (select 1 from db_setting where db_code = 'DB02') then return; end if;
  update sync_state set last_try = clock_timestamp() where only_row returning * into s;
  if s.secret is null then return; end if;
  p_full := p_full or s.applied is null;
  while more and i < 20 loop
    i := i + 1; v_msg := null;
    cmp := p_compare or s.compared_at is null or s.compared_at < now() - interval '20 hours' or s.error like 'Danh mục hai Database khác nhau%';
    begin
      a := sync_fetch('qaf_sync_out', jsonb_build_object('secret', s.secret, 'after', (select applied from sync_state), 'full', p_full, 'digest', cmp));
    exception when others then
      get stacked diagnostics v_msg = message_text;
    end;
    if v_msg is not null then perform sync_fail('FETCH', 'Không lấy được danh mục từ DB01: ' || v_msg, false); return; end if;
    more := sync_take(a);
  end loop;
end $$;

create or replace function public.qaf_sync_start(p_peer_key text) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp set statement_timeout to '60s' as $$
declare u integer := need('core.manage_accounts'); v_secret text := replace(gen_random_uuid()::text || gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); a jsonb; v_msg text;
begin
  if not exists (select 1 from db_setting where db_code = 'DB02') then perform refuse('Việc ghép đôi thực hiện tại DB02.'); end if;
  if coalesce(p_peer_key, '') !~ '^[A-Za-z0-9._-]+$' or length(p_peer_key) not between 20 and 400 then perform refuse('Khóa công khai của DB01 không hợp lệ.'); end if;
  update sync_state set peer_key = p_peer_key where only_row;
  begin a := sync_fetch('qaf_sync_pair', jsonb_build_object('p_secret', v_secret), current_setting('request.headers', true)::jsonb ->> 'authorization');
  exception when others then get stacked diagnostics v_msg = message_text; end;
  if v_msg is not null then perform refuse('Chưa ghép đôi được với DB01: ' || v_msg); end if;
  update sync_state set secret = v_secret, source = (a ->> 'source')::uuid, error = null, blocked = false where only_row;
  perform audit(u, 'PAIR', 'core_sync', 'DB01');
  perform sync_run(true);
  if to_regnamespace('cron') is not null then
    execute $c$select cron.schedule('qaf-core-sync', '*/5 * * * *', 'select qaf.sync_run()')$c$;
    execute $c$select cron.schedule('qaf-cron-log', '15 18 * * *', 'delete from cron.job_run_details where end_time < now() - interval ''7 days''')$c$;   -- nhat ky cua bo hen gio, khong phai du lieu QA
  end if;
  return sync_view(true);
end $$;
