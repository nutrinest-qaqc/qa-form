-- D2 phan 5d: dat mat khau tam cho tai khoan. Mat khau di thang toi phan dang nhap cua DB01; bang cua QA-FORM khong bao gio thay no.

-- Ham may chu "accounts" goi truoc khi dat mat khau, bang dung dang nhap cua nguoi bam. Tu choi o day thi khong dat gi.
create function public.qaf_account_gate(p_username text) returns jsonb language plpgsql security definer set search_path to qaf, pg_temp as $$
declare u integer := need('core.manage_accounts'); a auth_user; v_email text;
begin
  perform need_core();
  select * into a from auth_user where lower(username) = lower(btrim(coalesce(p_username, ''))) for update;
  if a.id is null then perform refuse('Không tìm thấy tài khoản.', 'NOT_FOUND'); end if;
  if a.id = u then perform refuse('Mật khẩu của chính mình đổi ở mục “Đổi mật khẩu”.'); end if;
  v_email := lower(a.username) || '@' || (select login_domain from db_setting);
  perform audit(u, 'SET_PASSWORD', 'account', a.username);                      -- chi ghi viec, khong ghi mat khau
  return jsonb_build_object('email', v_email, 'auth_id', coalesce(a.auth_uid, (select x.id from auth.users x where lower(x.email) = v_email)));
end $$;
-- Noi tai khoan voi nguoi dung vua tao ben phan dang nhap.
create function public.qaf_account_link(p_username text) returns boolean language plpgsql security definer set search_path to qaf, pg_temp as $$
declare n integer; u integer := need('core.manage_accounts');
begin
  perform need_core();
  update auth_user a set auth_uid = x.id from auth.users x where a.auth_uid is null and lower(a.username) = lower(btrim(p_username)) and lower(x.email) = lower(a.username) || '@' || (select login_domain from db_setting);
  get diagnostics n = row_count;
  if n > 0 then perform audit(u, 'LINK_SIGN_IN', 'account', p_username); end if;
  return exists (select 1 from auth_user where lower(username) = lower(btrim(p_username)) and auth_uid is not null);
end $$;
revoke all on function public.qaf_account_gate(text), public.qaf_account_link(text) from public, anon;
grant execute on function public.qaf_account_gate(text), public.qaf_account_link(text) to authenticated;

-- Dem viec va xem phieu co doi khong: trang dang mo hoi dinh ky, nhe hon doc ca danh sach.
create function public.qaf_my_count(p_record bigint default null) returns jsonb language plpgsql stable security definer set search_path to qaf, pg_temp as $$
declare u integer := need('iqc.view_iqcrecord');
begin
  return jsonb_build_object('n', (select count(*) from iqc_record r where r.data_use = data_use_now() and is_open(r.status) and work_kind(u, r) in ('returned', 'reopened', 'draft', 'check', 'approve', 'stuck')),
    'row_version', (select row_version from iqc_record where id = p_record and data_use = data_use_now()), 'status', (select status_name(status) from iqc_record where id = p_record and data_use = data_use_now()));
end $$;
revoke all on function public.qaf_my_count(bigint) from public, anon;
grant execute on function public.qaf_my_count(bigint) to authenticated;
