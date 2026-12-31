// Trang Sao lưu và lưu trữ: khóa, sao lưu, phục hồi, gói lưu trữ, gộp, nạp lại, trình đọc ngoại tuyến và sổ gói.
import { DATABASES } from "./config.js";
import { call, DB01 } from "./router.js";
import { hand } from "./export.js";
import { loadChoices } from "./lists.js";
import { newKey, readHead, readKey, readPack, shaFile } from "./pack.js";
import { checkRestore, importArchive, makeArchive, makeBackup, mergeArchives, mergeTicket, nudge, openBackup, previewArchive, restore } from "./lifecycle.js";
import { ask, button, dateBox, dateValue, field, fill, h, say, select, table, time } from "./ui.js";

const nice = (n) => Number(n).toLocaleString("vi-VN");
export const size = (n) => (n >= 1e6 ? `${(n / 1e6).toLocaleString("vi-VN", { maximumFractionDigits: 1 })} MB` : `${nice(Math.max(1, Math.round(n / 1000)))} KB`);
const KIND = { BACKUP: "Sao lưu", ARCHIVE: "Gói lưu trữ" };
const STATE = {
  NEW: ["Sẽ thêm vào", "Phiếu chưa có trong Database."], ADDED: ["Đã thêm vào", "Giữ nguyên mã phiếu và UUID cũ."], SAME: ["Đã có, giống hệt", "Không ghi gì."], NEWER: ["Gói có Revision mới hơn bản đang có", "Không tự ghép. Hãy báo quản trị."],
  DIFFERENT: ["Trùng phiếu nhưng khác nội dung", "Không ghi đè. Cần người xem xét."], CODE_TAKEN: ["Mã phiếu đã dùng cho phiếu khác", "Không ghi."], OTHER_DB: ["Sai Database", "Không ghi."], NOT_FINISHED: ["Phiếu chưa kết thúc hoặc khác loại hồ sơ", "Không ghi."],
};

export async function packsPage(main, me) {
  const boss = me.perms.includes("core.backup_data"), maker = me.perms.includes("iqc.export_archive"), loader = me.perms.includes("iqc.import_archive");
  if (!boss && !maker && !loader) return void fill(main, h("h1", {}, "Sao lưu và lưu trữ"), h("p", { class: "bad" }, "Bạn chưa có quyền dùng trang này."), h("p", { class: "help" }, "Quản trị hệ thống bấm “Cấp mọi quyền cho tôi” ở trang Tài khoản và quyền, hoặc giao vai trò tạo gói lưu trữ cho bạn."));
  const state = await call(DB01, "qaf_pack_state", {});
  const again = () => packsPage(main, me);
  const now = (use) => state.keys.find((k) => k.use === use && !k.retired);
  let busy = false;

  // Một việc dài tại một thời điểm, có thanh tiến độ. Rời trang giữa chừng thì trình duyệt hỏi lại.
  const leave = (event) => event.preventDefault();
  const long = (bar, work) => async () => {
    if (busy) throw new Error("Đang có một việc khác chạy. Hãy đợi xong.");
    busy = true; bar.hidden = false; bar.removeAttribute("value"); addEventListener("beforeunload", leave);
    try { await work((a, b) => { bar.max = b || 1; bar.value = a; }); } finally { busy = false; bar.hidden = true; removeEventListener("beforeunload", leave); }
  };
  const progress = () => h("progress", { hidden: true, class: "wide", "aria-label": "Tiến độ" });
  const picker = (accept, multiple = false) => h("input", { type: "file", accept, multiple });
  const keysOf = async (input) => { if (!input.files.length) throw new Error("Hãy chọn tệp khóa (.qafkey)."); return Promise.all([...input.files].map(readKey)); };
  const card = (title, ...body) => h("section", { class: "card" }, h("h2", {}, title), ...body);

  // -------------------------------------------------------------- khóa
  // Khóa chỉ được dùng sau khi người tạo chọn lại đúng tệp khóa vừa tải: chắc chắn tệp đã nằm trên máy.
  const create = (use) => async () => {
    const what = use === "BACKUP" ? "sao lưu" : "lưu trữ", old = now(use);
    const go = await ask({ title: `Tạo khóa ${what}`, messages: ["Trình duyệt tạo một tệp khóa và tải về máy này. Hệ thống không giữ bản nào của tệp khóa.", "Mất tệp khóa thì không ai mở được các gói đã khóa bằng nó. Hãy chép tệp khóa vào hai nơi an toàn, khác chỗ để gói.", ...(old ? ["Các gói cũ vẫn mở bằng khóa cũ. Đừng xóa tệp khóa cũ."] : [])], choices: [["ok", "Tạo và tải tệp khóa"]] });
    if (!go) return;
    const key = await newKey(use, state.environment), name = `QA-FORM_${state.environment}_khoa_${use === "BACKUP" ? "sao_luu" : "luu_tru"}_${key.id}.qafkey`;
    hand(name, key.file);
    const input = picker(".qafkey"), error = h("p", { class: "bad", role: "alert" });
    await new Promise((resolve) => {
      const dialog = h("dialog", { onclose: () => { dialog.remove(); resolve(); } }, h("h2", {}, "Chọn lại tệp khóa vừa tải"), h("p", {}, "Tệp vừa tải về: ", h("b", {}, name)), h("p", {}, "Chọn lại tệp đó để hệ thống biết bạn đã giữ được khóa. Chưa chọn thì khóa chưa được dùng."), input, error,
        h("p", { class: "buttons" }, button("Xác nhận", async () => {
          error.textContent = "";
          try {
            const back = await readKey(input.files[0]);
            if (back.id !== key.id) throw new Error("Đây là tệp khóa khác. Hãy chọn đúng tệp vừa tải.");
            await call(DB01, "qaf_pack_key", { p: { use, key_id: key.id, public: key.public } });
            dialog.close(); say(`Đã dùng khóa ${what} ${key.id}.`); await again();
          } catch (e) { error.textContent = e.message; }
        }), button("Bỏ khóa này", () => dialog.close(), { class: "plain" })));
      document.body.append(dialog); dialog.showModal();
    });
  };
  const keyCard = boss ? card("Khóa", h("p", { class: "help" }, "Hai loại khóa tách riêng: khóa sao lưu mở được toàn bộ dữ liệu, khóa lưu trữ chỉ mở được gói lưu trữ."),
    state.keys.length ? table(["Loại", "Mã khóa", "Người tạo", "Tạo lúc", "Tình trạng"], state.keys.map((k) => h("tr", { class: k.retired ? "old" : "" }, h("td", {}, KIND[k.use]), h("td", {}, h("code", {}, k.key_id)), h("td", {}, k.by), h("td", {}, time(k.at)), h("td", {}, k.retired ? "Đã thay, vẫn cần để mở gói cũ" : "Đang dùng")))) : h("p", { class: "note" }, "Chưa có khóa nào. Cần tạo khóa trước khi sao lưu hoặc lưu trữ."),
    h("p", { class: "buttons" }, button(now("BACKUP") ? "Thay khóa sao lưu" : "Tạo khóa sao lưu", create("BACKUP"), { class: now("BACKUP") ? "plain" : "" }), button(now("ARCHIVE") ? "Thay khóa lưu trữ" : "Tạo khóa lưu trữ", create("ARCHIVE"), { class: now("ARCHIVE") ? "plain" : "" }))) : null;

  // -------------------------------------------------------------- sao lưu
  const backupCard = () => {
    const key = now("BACKUP"), list = state.log.filter((l) => l.kind === "BACKUP"), last = list[0], base = list.find((l) => !l.base && l.checked_at && l.key_id === key?.key_id), bar = progress();
    const run = (from) => long(bar, async (tell) => {
      const made = await makeBackup({ key: key.public, environment: state.environment, base: from, tell });
      hand(made.name, made.blob);
      await again();
      say(`Đã tạo ${made.name} (${size(made.bytes)}). Hãy chép tệp sang nơi cất giữ rồi kiểm tệp ở mục “Kiểm tra tệp đã cất”.`);
    });
    return card("Sao lưu hai Database", h("p", {}, last ? ["Lần gần nhất: ", h("b", {}, time(last.made_at)), ` (${last.base ? "phần thay đổi" : "toàn bộ"}, ${size(last.bytes)}). `, last.checked_at ? h("span", { class: "good" }, "Đã kiểm tệp ở nơi cất giữ.") : h("span", { class: "bad" }, "Chưa xác nhận đã cất tệp.")] : h("span", { class: "bad" }, "Chưa sao lưu lần nào.")),
      h("p", { class: "help" }, "Nên làm: toàn bộ mỗi tuần, phần thay đổi mỗi ngày. Phần thay đổi tính từ bản toàn bộ gần nhất đã kiểm, nên khi phục hồi chỉ cần hai tệp. Mật khẩu không nằm trong bản sao lưu."), bar,
      h("p", { class: "buttons" }, button("Sao lưu toàn bộ", run(null), { disabled: !key }), button("Sao lưu phần thay đổi", run(base), { class: "plain", disabled: !base })),
      !key ? h("p", { class: "help" }, "Cần tạo khóa sao lưu trước.") : !base ? h("p", { class: "help" }, "Phần thay đổi dùng được sau khi có một bản toàn bộ đã kiểm.") : h("p", { class: "help" }, `Bản gốc: ${time(base.made_at)}, mã ${base.pack_id.slice(0, 8)}.`));
  };

  // -------------------------------------------------------------- kiểm tra tệp
  const checkCard = () => {
    const file = picker(".qafb,.qafa"), key = picker(".qafkey"), out = h("div"), bar = progress();
    return card("Kiểm tra tệp đã cất", h("p", { class: "help" }, "Mở nơi bạn cất tệp (ổ cứng ngoài, thư mục khác…) và chọn lại tệp. Hệ thống so dấu vân tay với sổ gói. Chọn thêm tệp khóa thì mở thử toàn bộ nội dung."), h("div", { class: "fields" }, field("Tệp gói *", file), field("Tệp khóa (không bắt buộc)", key)), bar,
      h("p", { class: "buttons" }, button("Kiểm tra", long(bar, async (tell) => {
        fill(out);
        if (!file.files[0]) throw new Error("Hãy chọn tệp gói.");
        const { head } = await readHead(file.files[0]), log = await call(DB01, "qaf_pack_check", { p: { sha256: await shaFile(file.files[0]) } });
        let opened = null;
        if (key.files.length) { const kinds = {}; await readPack(file.files[0], await keysOf(key), (x) => { kinds[x.t] = (kinds[x.t] ?? 0) + 1; }, tell); opened = kinds.record ?? 0; }
        await again();
        say(`Tệp nguyên vẹn, đúng gói ${head.pack_id.slice(0, 8)} lập lúc ${time(log.made_at)}.${opened === null ? "" : ` Mở thử được, có ${nice(opened)} phiếu.`}`);
      }))), out);
  };

  // -------------------------------------------------------------- tạo gói lưu trữ
  const archiveCard = async () => {
    const key = now("ARCHIVE"), c = await loadChoices(), out = h("div"), bar = progress(), reset = () => fill(out), from = dateBox("", { oninput: reset }), to = dateBox("", { oninput: reset });
    const factory = select([["", "Tất cả"], ...c.items.filter((i) => i.type === "FAC").map((i) => [i.id, i.name])], ""), form = select([["", "Tất cả"], ...c.forms.map((f) => [f.code, `${f.code} – ${f.title}`])], ""), status = select([["ALL", "Đã phê duyệt và đã hủy"], ["APPROVED", "Chỉ phiếu đã phê duyệt"], ["CANCELLED", "Chỉ phiếu đã hủy"]], "ALL");
    const use = state.uses.length > 1 ? select(state.uses, state.uses[0][0]) : null;
    const filter = () => ({ from: dateValue(from.querySelector(".qdate")), to: dateValue(to.querySelector(".qdate")), factory: factory.value, form: form.value, status: status.value, ...(use ? { use: use.value } : {}) });
    for (const el of [factory, form, status, use].filter(Boolean)) { el.addEventListener("input", reset); el.addEventListener("change", reset); }
    const look = async () => {
      const chosen = filter(), v = await previewArchive(chosen), left = v.left.slice(0, 200);
      fill(out, h("p", {}, h("b", {}, `${nice(v.records)} phiếu, ${nice(v.revisions)} Revision`), `, tệp khoảng ${size(v.size)}. Bao gồm đủ lô, từng mẫu, điều kiện, kết luận, xác nhận, nhật ký, biểu mẫu, tiêu chuẩn, bảng lấy mẫu và danh mục mà phiếu đã dùng.`),
        v.left.length ? h("details", {}, h("summary", {}, `${nice(v.left.length)} phiếu trong phạm vi không đưa vào gói`), table(["Phiếu", "Lý do", "Database"], left.map((x) => h("tr", {}, x.map((t) => h("td", {}, t))))), v.left.length > 200 ? h("p", { class: "help" }, `Còn ${nice(v.left.length - 200)} phiếu nữa.`) : null) : null,
        v.size > 3e8 ? h("p", { class: "note" }, "Gói lớn, có thể mất nhiều phút và dùng nhiều bộ nhớ. Nên chia theo quý hoặc theo nhà máy.") : null,
        v.records ? h("p", { class: "buttons" }, button("Tạo gói lưu trữ", long(bar, async (tell) => {
          const made = await makeArchive({ filter: chosen, key: key.public, environment: state.environment, by: me.name, tell });
          hand(made.name, made.blob);
          await again();
          say(`Đã tạo ${made.name} (${size(made.bytes)}). Hãy cất tệp rồi kiểm lại ở mục “Kiểm tra tệp đã cất”.`);
        }))) : null);
    };
    return card("Tạo gói lưu trữ", h("p", { class: "help" }, "Đóng hồ sơ của một kỳ vào một tệp mã hóa để đọc ngoại tuyến nhiều năm sau. Chỉ lấy phiếu mà mọi Revision đã phê duyệt hoặc đã hủy. Dữ liệu trong hai Database giữ nguyên."),
      key ? [h("div", { class: "fields" }, field("Ngày kiểm tra từ", from), field("đến", to), field("Nhà máy", factory), field("Biểu mẫu", form), field("Trạng thái", status), use ? field("Loại hồ sơ", use) : null), bar, h("p", { class: "buttons" }, button("Xem trước", look, { class: "plain" })), out] : h("p", { class: "note" }, "Chưa có khóa lưu trữ. Người có quyền sao lưu cần tạo khóa trước."),
      h("p", {}, h("a", { href: "reader.html", download: "QA-FORM_trinh_doc_ngoai_tuyen.html", class: "btn plain" }, "Tải trình đọc ngoại tuyến"), h("small", {}, " Một tệp HTML, mở bằng Chrome hoặc Edge, không cần mạng.")));
  };

  // -------------------------------------------------------------- gộp gói
  const mergeCard = () => {
    const files = picker(".qafa", true), key = picker(".qafkey", true), out = h("div"), bar = progress();
    return card("Gộp gói lưu trữ", h("p", { class: "help" }, "Ghép nhiều gói thành một gói mới; các gói nguồn giữ nguyên. Phiếu trùng và giống nhau chỉ giữ một. Phiếu trùng mà khác nội dung thì dừng và báo, không tạo gói."), h("div", { class: "fields" }, field("Các gói lưu trữ (chọn nhiều tệp) *", files), field("Tệp khóa của các gói *", key)), bar,
      h("p", { class: "buttons" }, button("Gộp", long(bar, async (tell) => {
        fill(out);
        const keys = await keysOf(key), list = [...files.files], packId = crypto.randomUUID(), heads = await Promise.all(list.map(readHead));
        if (!now("ARCHIVE")) throw new Error("Chưa có khóa lưu trữ.");
        // Gói gộp được ghi vào sổ như gói thật, nên mọi gói nguồn cũng phải có trong sổ.
        const strange = [];
        for (const f of list) await call(DB01, "qaf_pack_check", { p: { sha256: await shaFile(f) } }).catch((e) => { if (e.code !== "NOT_FOUND") throw e; strange.push(f.name); });
        if (strange.length && !(await ask({ title: "Có gói không nằm trong sổ", messages: [`Hệ thống không xác nhận được nguồn của: ${strange.join(", ")}.`, "Gộp vào thì gói mới sẽ mang theo hồ sơ chưa rõ nguồn."], choices: [["ok", "Tôi biết nguồn, vẫn gộp", "danger"]] }))) return;
        const made = await mergeArchives({ files: list, keys, key: now("ARCHIVE").public, by: me.name, packId, ticket: list.length > 1 ? await mergeTicket(packId, heads.map((x) => x.head.pack_id)) : null, tell });
        if (made.conflicts.length) return void fill(out, h("p", { class: "bad" }, `Không tạo gói: ${nice(made.conflicts.length)} phiếu trùng mã UUID nhưng khác nội dung.`), table(["Phiếu", "Gói thứ nhất", "Gói thứ hai"], made.conflicts.slice(0, 200).map((x) => h("tr", {}, x.map((t) => h("td", {}, t))))));
        hand(made.name, made.blob);
        await again();
        say(`Đã gộp ${list.length} gói thành ${made.name}: ${nice(made.counts.records)} phiếu, ${nice(made.twice)} phiếu trùng chỉ giữ một.`);
      }))), out);
  };

  // -------------------------------------------------------------- nạp lại
  const outcome = (out) => table(["Kết quả", "Số phiếu", "Ý nghĩa"], Object.entries(out).map(([k, list]) => h("tr", { class: ["DIFFERENT", "CODE_TAKEN", "NEWER", "OTHER_DB", "NOT_FINISHED"].includes(k) ? "warn" : "" }, h("td", {}, STATE[k][0]), h("td", {}, nice(list.length)), h("td", {}, STATE[k][1], ["SAME", "NEW", "ADDED"].includes(k) ? null : h("small", {}, list.slice(0, 30).map(([code]) => code).join(", "))))));
  const importCard = () => {
    const file = picker(".qafa"), key = picker(".qafkey"), out = h("div"), bar = progress();
    const open = async () => { if (!file.files[0]) throw new Error("Hãy chọn gói lưu trữ."); return { file: file.files[0], keys: await keysOf(key) }; };
    return card("Nạp lại hồ sơ từ gói lưu trữ", h("p", { class: "help" }, "Đưa phiếu về đúng Database cũ, giữ nguyên mã phiếu và UUID. Phiếu đang có không bị ghi đè; nạp hai lần không sinh bản trùng."), h("div", { class: "fields" }, field("Gói lưu trữ *", file), field("Tệp khóa *", key)), bar,
      h("p", { class: "buttons" }, button("Xem trước", long(bar, async (tell) => {
        fill(out);
        const chosen = await open(), known = await call(DB01, "qaf_pack_check", { p: { sha256: await shaFile(chosen.file) } }).then(() => true, (e) => { if (e.code !== "NOT_FOUND") throw e; return false; });
        const v = await importArchive({ ...chosen, check: true, tell });
        fill(out, h("p", {}, `Gói lập lúc ${time(v.manifest.made_at)} bởi ${v.manifest.by}.`), known ? null : h("p", { class: "note bad" }, "Gói này không có trong sổ gói của hệ thống. Chỉ nạp khi bạn biết chắc nguồn của nó."), outcome(v.out),
          v.out.NEW ? h("p", { class: "buttons" }, button(`Nạp ${nice(v.out.NEW.length)} phiếu`, async () => {
            if (!known && !(await ask({ title: "Nạp gói không có trong sổ?", messages: ["Hệ thống không xác nhận được gói này do chính nó lập ra. Phiếu nạp vào sẽ được coi như phiếu đã phê duyệt."], choices: [["ok", "Tôi biết nguồn, vẫn nạp", "danger"]] }))) return;
            await long(bar, async (t) => { const done = await importArchive({ ...chosen, check: false, tell: t }); fill(out, outcome(done.out)); say(`Đã nạp ${nice(done.out.ADDED?.length ?? 0)} phiếu.`); })();
          })) : h("p", { class: "help" }, "Không có phiếu nào cần nạp."));
      }), { class: "plain" })), out);
  };

  // -------------------------------------------------------------- phục hồi
  const restoreCard = () => {
    const files = picker(".qafb", true), key = picker(".qafkey"), out = h("div"), bar = progress();
    return h("details", { class: "card" }, h("summary", {}, h("b", {}, "Phục hồi cả Database từ bản sao lưu")), h("p", { class: "help" }, "Chỉ dùng khi một Database bị mất và đã được dựng lại, còn trống. Database đang có dữ liệu thì hệ thống từ chối, nên không thể ghi đè nhầm. Phục hồi DB01 trước, ghép đôi ở trang Hai Database, rồi phục hồi DB02."),
      h("div", { class: "fields" }, field("Bản toàn bộ, kèm bản phần thay đổi mới nhất nếu có *", files), field("Tệp khóa sao lưu *", key)), bar,
      h("p", { class: "buttons" }, button("Đọc bản sao lưu và kiểm tra", long(bar, async (tell) => {
        fill(out);
        const b = await openBackup([...files.files], await keysOf(key), tell), checks = await Promise.all(DATABASES.map((db) => checkRestore(b, db.name).then((v) => v.problems, (e) => [e.message])));
        fill(out, h("p", {}, `Bản sao lưu nguyên vẹn, lập lúc ${time(b.at)}.`), DATABASES.map((db, i) => h("div", {}, h("h3", {}, `${db.name}: ${nice(b.sides[db.name].records.length)} phiếu`), checks[i].length ? h("ul", {}, checks[i].map((t) => h("li", { class: "bad" }, t))) : button(`Phục hồi ${db.name}`, async () => {
          if (!(await ask({ title: `Phục hồi ${db.name}?`, messages: ["Dữ liệu trong bản sao lưu sẽ được ghi vào Database trống này. Trong lúc chạy, Database chỉ đọc. Mất mạng giữa chừng thì bấm lại, hệ thống làm tiếp.", "Xong, mỗi người dùng cần được đặt mật khẩu mới, vì mật khẩu không nằm trong bản sao lưu."], choices: [["ok", "Phục hồi"]] }))) return;
          await long(bar, async (t) => { const n = await restore(b, db.name, t); say(`Đã phục hồi ${db.name}: ${nice(n.iqc_record)} Revision, ${nice(n.iqc_sample_result)} kết quả mẫu, ${nice(n.audit_log)} dòng nhật ký, đã đếm lại đủ.`); if (db === DB01) await nudge().catch(() => {}); })();
          await again();
        }))));
      }), { class: "plain" })), out);
  };

  // -------------------------------------------------------------- sổ gói
  const logCard = () => card("Sổ gói", state.log.length ? table(["Lập lúc", "Loại", "Phạm vi", "Số phiếu", "Dung lượng", "Người lập", "Tệp đã cất"], state.log.map((l) => h("tr", {}, h("td", {}, time(l.made_at)), h("td", {}, KIND[l.kind], h("small", {}, l.pack_id.slice(0, 8))), h("td", {}, l.scope.map(([a, b]) => h("small", {}, `${a}: ${b}`))),
    h("td", {}, nice(l.kind === "ARCHIVE" ? l.counts.records ?? 0 : Object.values(l.counts).reduce((n, c) => n + (c.iqc_record ?? 0), 0)), l.kind === "BACKUP" ? h("small", {}, "Revision") : null), h("td", {}, size(l.bytes)), h("td", {}, l.made_by),
    h("td", {}, l.checked_at ? h("span", { class: "good" }, `Đã kiểm ${time(l.checked_at)} bởi ${l.checked_by}`) : h("span", { class: "bad" }, "Đã tạo, chưa kiểm"))))) : h("p", { class: "help" }, "Chưa có gói nào."), h("p", { class: "help" }, "“Đã tạo” chỉ nghĩa là trình duyệt đã nhận tệp. “Đã kiểm” nghĩa là có người chọn lại tệp từ nơi cất giữ và dấu vân tay khớp."));

  fill(main, h("h1", {}, "Sao lưu và lưu trữ"), h("p", { class: "help" }, "Mọi tệp được tạo và mã hóa ngay trên máy bạn. Hệ thống không giữ bản sao của tệp và không giữ khóa mở gói."),
    state.loading ? h("p", { class: "note bad" }, `Đang phục hồi dở từ bản ${state.loading.pack_id.slice(0, 8)}, bắt đầu ${time(state.loading.at)}. Hãy chọn lại đúng tệp để làm tiếp.`) : null,
    now("BACKUP") && now("ARCHIVE") ? null : keyCard, boss ? backupCard() : null, maker ? await archiveCard() : null, checkCard(), maker ? mergeCard() : null, loader ? importCard() : null, now("BACKUP") && now("ARCHIVE") ? keyCard : null, boss ? restoreCard() : null, logCard());
}
