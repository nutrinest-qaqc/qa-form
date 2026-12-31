import { DATABASES } from "./config.js";
import { call, changePassword, DB01, DB02, healthAll, nudge, setPassword } from "./router.js";
import { ask, fill, button, field, h, say, table, time } from "./ui.js";
import { forgetChoices } from "./lists.js";

const DUTY = { ENTRY: "Nhập liệu", CHECK: "Giám sát", APPROVE: "Phê duyệt", REOPEN: "Mở lại phiếu" };
const NEW_LENGTH = 8;

export function randomPassword() {
  const letters = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"; // bỏ các chữ dễ đọc nhầm
  const bytes = crypto.getRandomValues(new Uint32Array(14));
  return [...bytes].map((b) => letters[b % letters.length]).join("");
}

// ------------------------------------------------------------------ mật khẩu của tôi
export function passwordPage(main, forced) {
  const input = (auto) => h("input", { type: "password", autocomplete: auto, required: true });
  const [old, next, again] = [input("current-password"), input("new-password"), input("new-password")];
  fill(main, h("h1", {}, "Đổi mật khẩu"), forced ? h("p", { class: "note" }, "Mật khẩu này do người quản trị đặt tạm. Hãy đổi sang mật khẩu của riêng bạn trước khi làm việc.") : null, h("form", { class: "narrow", onsubmit: (e) => e.preventDefault() },
    field("Mật khẩu hiện tại *", old), field(`Mật khẩu mới * (ít nhất ${NEW_LENGTH} ký tự)`, next), field("Nhập lại mật khẩu mới *", again), button("Đổi mật khẩu", async () => {
      if (next.value.length < NEW_LENGTH) throw new Error(`Mật khẩu mới cần ít nhất ${NEW_LENGTH} ký tự.`);
      if (next.value !== again.value) throw new Error("Hai lần nhập mật khẩu mới không giống nhau.");
      if (next.value === old.value) throw new Error("Mật khẩu mới phải khác mật khẩu hiện tại.");
      await changePassword(old.value, next.value);
      say("Đã đổi mật khẩu. Các nơi khác đang đăng nhập bằng tài khoản này phải đăng nhập lại.");
      location.hash = "#/work";
      if (forced) location.reload();
    })));
}

// ------------------------------------------------------------------ tài khoản và quyền
export async function accountsPage(main, me) {
  const data = await call(DB01, "qaf_accounts");
  const groupName = Object.fromEntries(data.groups.map((g) => [g.name, g.label]));
  const facName = Object.fromEntries(data.factories.map((f) => [f.code, f.name]));

  const temporary = async (username) => {
    const answer = await ask({ title: `Đặt mật khẩu tạm cho ${username}`, messages: ["Mật khẩu cũ (nếu có) hết tác dụng. Người này phải đổi mật khẩu ở lần đăng nhập đầu tiên."], choices: [["ok", "Tạo mật khẩu tạm"]] });
    if (!answer) return;
    const password = randomPassword();
    await setPassword(username, password);
    await nudge();
    await ask({ title: `Mật khẩu tạm của ${username}`, messages: [password, "Chỉ hiện một lần. Hãy gửi riêng cho đúng người."], choices: [["copy", "Chép và đóng"]] }).then((r) => r && navigator.clipboard.writeText(password));
    await accountsPage(main, me);
  };

  const edit = (a) => {
    const name = h("input", { value: a?.username ?? "", readonly: Boolean(a), autocomplete: "off" });
    const show = h("input", { value: a?.display_name ?? "", maxlength: "200" });
    const job = h("input", { value: a?.job_title ?? "", maxlength: "200" });
    const box = (checked, data) => h("input", { type: "checkbox", checked: Boolean(checked), data });
    const active = box(a?.active ?? true);
    const uat = box(a?.uat_only);
    const roles = data.groups.map((g) => [g, box(a?.groups.includes(g.name))]);
    const scopes = Object.keys(DUTY).map((duty) => [duty, data.factories.filter((f) => f.status === "ACTIVE" || a?.factories[duty]?.includes(f.code)).map((f) => [f, box(a?.factories[duty]?.includes(f.code))])]);
    const blocks = Object.fromEntries(scopes.map(([duty, list]) => [duty, h("fieldset", {}, h("legend", {}, `Nhà máy được giao: ${DUTY[duty]}`), list.map(([f, b]) => h("label", { class: "check" }, b, f.name)))]));
    const sync = () => {
      const duties = new Set(roles.filter(([, b]) => b.checked).flatMap(([g]) => g.duties));
      for (const [duty, block] of Object.entries(blocks)) block.hidden = !duties.has(duty);
    };
    roles.forEach(([, b]) => b.addEventListener("change", sync));
    sync();
    const error = h("p", { class: "bad", role: "alert" });
    const dialog = h("dialog", { class: "wide", onclose: () => dialog.remove() }, h("h2", {}, a ? `Tài khoản ${a.username}` : "Thêm tài khoản"),
      field(a ? "Tên đăng nhập" : "Tên đăng nhập *", name, a ? "Không đổi được." : "Chữ không dấu, số, dấu chấm, gạch dưới, gạch ngang."), field("Họ tên hiển thị *", show), field("Chức danh", job), h("label", { class: "check" }, active, "Đang hoạt động (bỏ chọn để khóa)"), h("label", { class: "check" }, uat, "Chỉ dùng cho UAT"),
      h("fieldset", {}, h("legend", {}, "Vai trò và quyền"), roles.map(([g, b]) => h("label", { class: "check" }, b, g.label))), Object.values(blocks), h("p", { class: "help" }, "Có vai trò nhưng chưa giao nhà máy thì chưa làm được việc đó. Ba cấp xác nhận phải là ba người khác nhau."), error,
      h("p", { class: "buttons" }, button("Lưu", async () => {
        const factories = {};
        for (const [duty, list] of scopes) {
          const codes = blocks[duty].hidden ? [] : list.filter(([, b]) => b.checked).map(([f]) => f.code);
          if (codes.length) factories[duty] = codes;
        }
        try {
          await call(DB01, "qaf_account_save", { p: { ...(a ? { id: a.id } : { username: name.value }), display_name: show.value, job_title: job.value, active: active.checked, uat_only: uat.checked, groups: roles.filter(([, b]) => b.checked).map(([g]) => g.name), factories } });
        } catch (e) { error.textContent = e.message; return; }
        dialog.close();
        const both = await nudge();
        if (a?.id === me.id) { location.reload(); return; }
        say(both ? "Đã lưu, có hiệu lực trên cả hai Database." : "Đã lưu tại DB01. DB02 chưa nhận được, sẽ tự lấy trong vài phút.", !both);
        await accountsPage(main, me);
      }), h("button", { type: "button", class: "plain", onclick: () => dialog.close() }, "Đóng")));
    document.body.append(dialog);
    dialog.showModal();
  };

  // Quản trị hệ thống tự cấp đủ mọi vai trò và mọi nhà máy đang dùng. Database chỉ nhận khi người bấm là quản trị.
  const mine = data.accounts.find((a) => a.id === me.id);
  const factories = data.factories.filter((f) => f.status === "ACTIVE").map((f) => f.code);
  const lacking = mine?.groups.includes("QAF_ADMIN") ? data.groups.filter((g) => !mine.groups.includes(g.name)) : [];
  const short = mine?.groups.includes("QAF_ADMIN") && (lacking.length || Object.keys(DUTY).some((d) => factories.some((f) => !mine.factories[d]?.includes(f))));
  const grantAll = async () => {
    const answer = await ask({ title: `Cấp mọi quyền cho ${mine.username}?`, messages: [`Thêm ${lacking.length} vai trò còn thiếu, gồm nhập phiếu, giám sát, phê duyệt, soạn và phát hành danh mục, tiêu chuẩn, biểu mẫu, xuất dữ liệu và xóa dữ liệu, tại mọi nhà máy đang dùng.`,
      "Quy tắc ba người khác nhau vẫn giữ: bạn không tự giám sát hoặc phê duyệt phiếu do chính bạn lập."], choices: [["ok", "Cấp mọi quyền"]] });
    if (!answer) return;
    await call(DB01, "qaf_account_save", { p: { id: mine.id, display_name: mine.display_name, job_title: mine.job_title, active: true, uat_only: mine.uat_only, groups: data.groups.map((g) => g.name), factories: Object.fromEntries(Object.keys(DUTY).map((d) => [d, [...new Set([...factories, ...(mine.factories[d] ?? [])])]])) } });
    await nudge();
    location.reload(); // quyền đọc một lần lúc mở trang
  };
  fill(main, h("header", { class: "head" }, h("h1", {}, "Tài khoản và quyền"), h("div", { class: "buttons" }, short ? button("Cấp mọi quyền cho tôi", grantAll, { class: "plain" }) : null, button("Thêm tài khoản", () => edit(null)))),
    table(["Tên đăng nhập", "Họ tên", "Vai trò", "Nhà máy được giao", "Tình trạng", ""], data.accounts.map((a) => h("tr", { class: a.active ? "" : "old" }, h("td", {}, a.username), h("td", {}, a.display_name, a.job_title ? h("small", {}, a.job_title) : null), h("td", {}, a.groups.map((g) => h("small", {}, groupName[g] ?? g))),
      h("td", {}, Object.entries(a.factories).map(([d, codes]) => h("small", {}, `${DUTY[d] ?? d}: ${codes.map((c) => facName[c] ?? c).join(", ")}`))), h("td", {}, a.active ? (a.can_sign_in ? "Đang dùng" : "Chưa có mật khẩu") : "Đã khóa", a.uat_only ? h("small", {}, "Chỉ UAT") : null),
      h("td", {}, h("div", { class: "buttons" }, button("Sửa", () => edit(a), { class: "plain small" }), a.id !== me.id ? button("Đặt mật khẩu", () => temporary(a.username), { class: "plain small" }) : null))))));
}

// ------------------------------------------------------------------ hệ thống
// Một phiếu chiếm bao nhiêu và với tốc độ 30 ngày qua thì bao lâu nữa tới 70%.
export function sizeText(z) {
  const each = z.revisions ? z.record_bytes / z.revisions : 0, recent = Object.values(z.days).reduce((n, d) => n + d, 0), first = Object.keys(z.days).sort()[0];
  const days = first ? Math.min(30, Math.max(1, Math.round((Date.now() - Date.parse(first)) / 864e5) + 1)) : 0, daily = days ? recent / days : 0;
  const room = (z.limit_mb * 0.7 - z.real_mb) * 1048576, left = daily && each ? Math.floor(room / (daily * each)) : null;
  return `${z.db}: ${z.revisions} phiếu và Revision, trung bình ${Math.round(each / 1024)} KB mỗi phiếu${z.revisions < 200 ? " (còn ít phiếu nên cao hơn thực tế nhiều)" : ""}. ${recent} phiếu mới trong ${days} ngày qua. ${room <= 0 ? "Đã quá 70%." : left === null || z.revisions < 200 ? "Chưa đủ số phiếu để ước lượng ngày tới 70%." : `Giữ tốc độ này thì khoảng ${left} ngày nữa tới 70%.`}${z.trial_until ? " Đang giả lập đầy để thử." : ""}`;
}

export async function systemPage(main, me) {
  const admin = me.perms.includes("core.manage_accounts");
  const boss = me.perms.includes("core.backup_data");
  const [states, sizes, a, b, packs] = await Promise.all([healthAll(), admin ? Promise.all(DATABASES.map((db) => call(db, "qaf_storage", {}).catch(() => null))) : [], call(DB01, "qaf_sync_state").catch(() => null), call(DB02, "qaf_sync_state").catch(() => null), boss ? call(DB01, "qaf_pack_state", {}).catch(() => null) : null]);
  const last = packs?.log.find((l) => l.kind === "BACKUP"), stale = !last || Date.now() - new Date(last.made_at) > 8 * 864e5;
  const again = () => systemPage(main, me);
  const run = (mode, done) => async () => {
    const state = await call(DB02, "qaf_sync_now", { p_mode: mode });
    say(state.error ? `Chưa xong: ${state.error}` : done, Boolean(state.error));
    await again();
  };
  const level = (pct) => (pct >= 85 ? "Ngừng nhận phiếu mới" : pct >= 70 ? "Sắp đầy" : pct >= 50 ? "Quá nửa" : "Bình thường");
  const file = h("input", { type: "file", accept: "application/json" });
  fill(main, h("h1", {}, "Hai Database"),
    table(["Database", "Kết nối", "Dung lượng", "Số phiếu", "Nhận phiếu mới"], states.map(({ db, health, error }) => h("tr", {}, h("td", {}, db.name), h("td", { class: health ? "good" : "bad" }, health ? "Được" : error.message),
      h("td", {}, health ? [h("progress", { max: 100, value: health.used_pct }), ` ${health.used_mb} / ${health.limit_mb} MB (${health.used_pct}%) – ${level(health.used_pct)}`] : "—"), h("td", {}, String(health?.records ?? "—")), h("td", {}, health ? (health.can_create ? "Có" : "Không") : "—")))),
    packs ? h("p", { class: stale || !last.checked_at ? "note" : "" }, last ? `Sao lưu gần nhất: ${time(last.made_at)}${last.checked_at ? ", đã kiểm tệp" : ", chưa kiểm tệp ở nơi cất"}.${stale ? " Đã quá 8 ngày." : ""} ` : "Chưa sao lưu lần nào. ", h("a", { href: "#/packs" }, "Mở trang Sao lưu và lưu trữ ›")) : null,
    sizes.some(Boolean) ? h("ul", { class: "help" }, sizes.filter(Boolean).map((z) => h("li", {}, sizeText(z)))) : null,
    h("h2", {}, "Đồng bộ danh mục DB01 → DB02"),
    b ? h("dl", {}, [["Ghép đôi", b.paired ? "Đã ghép" : "Chưa ghép"], ["Phiên bản danh mục", `DB01: ${a?.no ?? "?"} · DB02: ${b.no ?? "chưa có"}`], ["Tình trạng", b.error ? `Lỗi: ${b.error}` : b.ready ? "Khớp, không có lỗi" : "DB02 chưa sẵn sàng"], ["Lần thành công gần nhất", time(b.last_ok) || "—"], ["So sánh toàn bộ gần nhất", time(b.compared_at) || "—"], ["Số lần thử lại", String(b.tries ?? 0)]].map(([k, v]) => [h("dt", {}, k), h("dd", { class: k === "Tình trạng" ? (b.error || !b.ready ? "bad" : "good") : "" }, v)])) : h("p", { class: "bad" }, "Không đọc được DB02."),
    b?.blocked ? h("p", { class: "note bad" }, "DB02 đang ngừng nhận phiếu mới để không dùng danh mục sai. Phiếu cũ vẫn mở được. Bấm “Gửi lại”; nếu vẫn lỗi, bấm “Chép lại toàn bộ”.") : null,
    admin && b ? h("p", { class: "buttons" }, b.paired ? [button("Gửi lại ngay", run(null, "Đã đồng bộ.")), button("So sánh hai bên", run("COMPARE", "Hai Database giống nhau."), { class: "plain" }), button("Chép lại toàn bộ", run("FULL", "Đã chép lại toàn bộ danh mục."), { class: "plain" })]
      : button("Ghép đôi hai Database", async () => { const state = await call(DB02, "qaf_sync_start", { p_peer_key: DATABASES[0].key }); say(state.error ? `Đã ghép đôi nhưng chưa chép được danh mục: ${state.error}` : "Đã ghép đôi và chép danh mục lần đầu.", Boolean(state.error)); await again(); })) : null,
    b?.log?.length ? h("details", {}, h("summary", {}, "Nhật ký đồng bộ"), table(["Thời gian", "Loại", "Nội dung"], b.log.map((l) => h("tr", {}, h("td", {}, time(l.at)), h("td", {}, l.kind ?? ""), h("td", {}, l.note ?? (l.ok ? "Đạt" : "Lỗi")))))) : null,
    admin && states[0].health?.stage === "TEST" ? h("section", { class: "card" }, h("h2", {}, "Dữ liệu giả để thử"), h("p", { class: "help" }, "Chỉ dùng khi hai Database còn là nơi thử. Database từ chối tệp có tên không ghi chữ FAKE."), h("p", { class: "buttons" }, file, button("Nạp tệp dữ liệu giả", async () => {
      await loadFake(file.files[0]);
      forgetChoices();
      await again();
    })), h("p", {}, h("a", { href: "#/check" }, "Chạy kiểm tra tự động trên hai Database ›"), " · ", h("a", { href: "#/load" }, "Thử tải, mất mạng, đầy dung lượng ›"))) : null);
}

export async function loadFake(file) {
  if (!file) throw new Error("Hãy chọn tệp trước.");
  let p;
  try { p = JSON.parse(await file.text()); } catch { throw new Error("Tệp này không phải tệp dữ liệu giả hợp lệ."); }
  const n = await call(DB01, "qaf_fake_load", { p });
  const total = Object.values(n).reduce((x, y) => x + y, 0);
  const both = await nudge();
  say(`Đã nạp ${total} dòng dữ liệu giả vào DB01${both ? " và chuyển sang DB02" : ". DB02 chưa nhận được, hãy bấm Gửi lại"}.`, !both);
  return n;
}
