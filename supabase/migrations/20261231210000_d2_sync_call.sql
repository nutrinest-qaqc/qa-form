-- DB02 goi qaf_sync_out(p jsonb) cua DB01: noi dung phai nam trong tham so p.

create or replace function qaf.sync_fetch(p_fn text, p_body jsonb, p_bearer text default null) returns jsonb language plpgsql set search_path to qaf, extensions, pg_temp as $$
declare st integer; body text; j jsonb; u text := (select replace(issuer, '/auth/v1', '') from db_setting) || '/rest/v1/rpc/' || p_fn; k text := (select peer_key from sync_state); v text;
begin
  perform http_set_curlopt('CURLOPT_TIMEOUT_MS', case when (p_body -> 'p' ->> 'full')::boolean then '20000' else '8000' end);
  execute 'select r.status, r.content from http((''POST'', $1, array[http_header(''apikey'', $2)] || case when $3 is null then array[]::http_header[] else array[http_header(''Authorization'', $3)] end, ''application/json'', $4)::http_request) r' into st, body using u, k, p_bearer, p_body::text;
  begin j := body::jsonb; exception when others then j := null; end;
  if st <> 200 or j is null then v := coalesce(j ->> 'message', left(body, 200), ''); raise exception 'DB01 trả lời lỗi % %', st, v; end if;
  return j;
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
      a := sync_fetch('qaf_sync_out', jsonb_build_object('p', jsonb_build_object('secret', s.secret, 'after', (select applied from sync_state), 'full', p_full, 'digest', cmp)));
    exception when others then
      get stacked diagnostics v_msg = message_text;
    end;
    if v_msg is not null then perform sync_fail('FETCH', 'Không lấy được danh mục từ DB01: ' || v_msg, false); return; end if;
    more := sync_take(a);
  end loop;
end $$;
