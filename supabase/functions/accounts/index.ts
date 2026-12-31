// Đặt mật khẩu tạm cho một tài khoản QA-FORM đã khai báo. Chỉ có tác dụng ở DB01.
// Quyền do Database quyết định: hàm gọi qaf_account_gate bằng đúng đăng nhập của người bấm.
const ORIGINS = ["https://nutrinest-qaqc.github.io", "https://nthanhson2015.github.io"];
const MIN_LENGTH = 8;

function adminKey() {
  const all = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (all) {
    const keys = JSON.parse(all);
    const key = keys.default ?? Object.values(keys)[0];
    if (key) return key;
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
}

Deno.serve(async (request) => {
  const origin = request.headers.get("origin") ?? "";
  const cors = {
    "Access-Control-Allow-Origin": ORIGINS.includes(origin) ? origin : ORIGINS[0],
    "Access-Control-Allow-Headers": "authorization, apikey, content-type",
    "Access-Control-Allow-Methods": "POST",
    Vary: "Origin",
  };
  const answer = (status, body) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return answer(405, { message: "Chỉ nhận POST" });

  try {
    const base = Deno.env.get("SUPABASE_URL");
    const body = await request.json().catch(() => ({}));
    const username = String(body.username ?? "");
    const password = String(body.password ?? "");
    if (password.length < MIN_LENGTH) return answer(400, { message: `Mật khẩu cần ít nhất ${MIN_LENGTH} ký tự.` });

    const asUser = {
      apikey: request.headers.get("apikey") ?? "",
      Authorization: request.headers.get("authorization") ?? "",
      "Content-Type": "application/json",
    };
    const ask = (name) =>
      fetch(`${base}/rest/v1/rpc/${name}`, { method: "POST", headers: asUser, body: JSON.stringify({ p_username: username }) });
    const gate = await ask("qaf_account_gate");
    const allowed = await gate.json().catch(() => null);
    if (!gate.ok) return answer(gate.status, allowed ?? { message: "Không kiểm tra được quyền." });

    const key = adminKey();
    const asAdmin = { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" };
    const fields = { password, user_metadata: { must_change: true } };
    const done = allowed.auth_id
      ? await fetch(`${base}/auth/v1/admin/users/${allowed.auth_id}`, { method: "PUT", headers: asAdmin, body: JSON.stringify(fields) })
      : await fetch(`${base}/auth/v1/admin/users`, {
          method: "POST",
          headers: asAdmin,
          body: JSON.stringify({ ...fields, email: allowed.email, email_confirm: true }),
        });
    if (!done.ok) {
      const why = await done.json().catch(() => ({}));
      return answer(done.status === 422 ? 422 : 502, { message: `Phần đăng nhập từ chối: ${why.msg ?? why.message ?? done.status}` });
    }
    const link = await ask("qaf_account_link");
    if (!link.ok || (await link.json()) !== true) return answer(502, { message: "Đã đặt mật khẩu nhưng chưa nối được tài khoản. Hãy bấm lại." });
    return answer(200, { ok: true });
  } catch {
    return answer(500, { message: "Hàm đặt mật khẩu gặp lỗi." });          // không trả chi tiết ra ngoài
  }
});
