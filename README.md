# QA-FORM ONLINE

Một trang Web, hai Database Supabase dùng chung (DB01, DB02). Địa chỉ: https://nutrinest-qaqc.github.io/qa-form/

**Giai đoạn hiện tại: bản thử với dữ liệu giả, chưa vận hành chính thức.**
Trang Web đã có: thử tải, mất mạng và đầy dung lượng (chỉ ở giai đoạn thử), đăng nhập, đổi mật khẩu, tài khoản và quyền, danh sách phiếu, công việc của tôi, nhập và duyệt phiếu, mở lại, đổi tiêu chuẩn, lịch sử, in PDF và xuất Excel một phiếu, xuất danh sách phiếu, xuất dữ liệu tổng hợp của cả hai Database, khai báo danh mục, tiêu chuẩn và kế hoạch lấy mẫu, thư viện trường, cấu trúc danh mục, biểu mẫu và nhập thử, đồng bộ hai Database.

| Thư mục | Nội dung |
|---|---|
| `docs/` | Trang Web, chạy bằng GitHub Pages |
| `supabase/migrations/` | Cấu trúc Database, dùng chung cho cả hai project |
| `supabase/functions/accounts/` | Đặt mật khẩu tạm; quyền do Database kiểm tra |

## Database

- Bảng nằm trong schema `qaf`, không mở qua API. Trang Web chỉ gọi các hàm `qaf_*` trong `public`; hàm tự kiểm tra người dùng, quyền và nhà máy.
- Tệp trong `supabase/migrations/` chạy trên **cả hai** Database. Tệp đã chạy thì không sửa, chỉ thêm tệp mới.
- DB01 giữ dữ liệu dùng chung và đăng nhập; DB02 có bản sao chỉ đọc. Tệp mới muốn sửa bảng dùng chung phải đặt `qaf.core_sync` để chạy được ở DB02.
- Project mới: chạy `select qaf.setup('DB01', 'https://<mã DB01>.supabase.co', 'FAKE');` một lần (DB02 cũng ghi địa chỉ của DB01). Hai project thử dùng lại khai báo của D1 nên không cần.

## Quy tắc

Kho này công khai. Không đưa vào: mật khẩu, secret key, `service_role`, dữ liệu thật, Master Data, tên nhà cung cấp, hồ sơ nội bộ.
Chỉ khóa **publishable** được ghi trong `docs/config.js`.

## Đồng bộ danh mục

- Danh mục, tiêu chuẩn, biểu mẫu, tài khoản và quyền chỉ sửa ở DB01. Mỗi lần sửa thành một gói có số thứ tự.
- DB02 tự hỏi DB01 mỗi 5 phút, và ngay sau khi có người lưu tài khoản, danh mục, tiêu chuẩn, trường hoặc biểu mẫu. Gói phải liền số, đúng mã kiểm tra; mỗi ngày so sánh toàn bộ một lần.
- Gói sai hoặc thiếu thì DB02 ngừng nhận phiếu mới, phiếu cũ vẫn dùng được. Quản trị bấm **Gửi lại** hoặc **Chép lại toàn bộ** ở trang **Hai Database**.
- Khóa ghép đôi do DB02 tự sinh khi quản trị bấm **Ghép đôi**; DB01 chỉ giữ mã băm.

## Tiêu chuẩn và kế hoạch lấy mẫu

- Mỗi thay đổi là một phiên bản: Nháp → Chờ duyệt → Đã phát hành. Bản đã phát hành bị khóa, muốn sửa thì tạo phiên bản mới; phiếu cũ giữ đúng phiên bản đã dùng.
- Người soạn hoặc sửa một phiên bản không được tự phát hành phiên bản đó.
- Số mẫu, Ac, Re của AQL do hệ thống tra từ bộ bảng đã phát hành; hệ thống không tự đặt số liệu.

## Cài đặt hai project mới

1. Hai project Supabase: `QA_WEB_1` là DB01, `QA_WEB_2` là DB02.
2. Mỗi project: Project Settings → Integrations → GitHub → chọn kho này, Working directory `.`, nhánh `main`, bật **Deploy to production**.
3. DB02: Authentication → Sign In / Providers → Third-Party Auth → Custom OIDC, Issuer URL `https://<mã DB01>.supabase.co/auth/v1`.
4. Ghi địa chỉ và khóa publishable vào `docs/config.js`; ghi địa chỉ trang Web vào `ORIGINS` của hàm `accounts`.
5. Chạy `qaf.setup` ở hai project, tạo người quản trị đầu tiên tại DB01, đăng nhập, mở **Hai Database** và bấm **Ghép đôi**.

## In PDF và xuất Excel

- Trình duyệt tự tạo tệp từ nội dung Database trả về; không có bản nào được lưu trên máy chủ. Mỗi lần xuất ghi một dòng nhật ký.
- PDF nhúng phông Noto Sans (`docs/fonts/`, giấy phép SIL Open Font License, xem `OFL-LICENSE.txt`), chỉ tải khi in PDF lần đầu.
- **Danh sách phiếu** xuất theo đúng bộ lọc và thứ tự đang xem, tối đa 2.000 phiếu một tệp.
- **Xuất dữ liệu tổng hợp** (`docs/dataset.js`): một tệp Excel, một trang tính, mỗi chỉ tiêu và mỗi mẫu một dòng, gộp phiếu của cả hai Database. Cần quyền `iqc.export_dataset`; xem các phiên bản cũ cần thêm `iqc.export_dataset_history`. Tệp chỉ được đưa ra khi số dòng ghi được bằng đúng số dòng hai Database đã đếm; một Database không trả lời thì không có tệp.

## Dashboard, quyền của quản trị và Thùng rác

- **Dashboard** (`docs/dashboard.js`, hàm `qaf_dashboard`): mỗi Database trả số đếm và tổng, trang Web cộng lại rồi mới tính tỷ lệ và trung bình. Kết quả chỉ tính trên phiếu đã phê duyệt. Mỗi con số có liên kết mở đúng các phiếu đó.
- Tài khoản có vai trò `QAF_ADMIN` tự cấp được mọi vai trò cho chính mình (nút **Cấp mọi quyền cho tôi**). Quy tắc ba người khác nhau khi giám sát, phê duyệt vẫn giữ. Chỉ `QAF_ADMIN` giao hoặc bỏ được vai trò `QAF_ADMIN` và `QAF_DATA_DELETE`.
- **Thùng rác** (`docs/trash.js`, bảng `qaf.trash`, `qaf.record_trash`): quyền `core.delete_data` xóa được phiếu ở mọi trạng thái, danh mục, tiêu chuẩn, kế hoạch lấy mẫu, biểu mẫu và trường (trừ trường hệ thống). Xóa là đánh dấu, bắt buộc có lý do, có nhật ký và khôi phục được; không có lệnh xóa vĩnh viễn.

## Sao lưu, gói lưu trữ và trình đọc ngoại tuyến

- Trang **Sao lưu và lưu trữ** (`docs/packs_page.js`, `docs/lifecycle.js`): trình duyệt đọc hai Database, tạo và mã hóa tệp ngay trên máy người dùng. Không có bản nào trên máy chủ, Database không giữ khóa mở gói.
- Định dạng gói (`docs/pack.js`): từng dòng JSON, nén gzip, chia khối, mỗi khối mã hóa AES-256-GCM; khóa của gói được bọc bằng khóa công khai RSA-OAEP 3072. Phần đầu gói và số thứ tự khối nằm trong phần được xác thực, nên sửa, cắt, đổi chỗ hoặc ghép khối đều bị phát hiện. Chỉ dùng WebCrypto có sẵn của trình duyệt.
- Hai loại khóa tách riêng: sao lưu (`.qafb`) và lưu trữ (`.qafa`). Khóa mở gói chỉ nằm trong tệp `.qafkey`; mất tệp này thì không mở được gói.
- **Sao lưu** gồm cả hai Database trong một tệp: toàn bộ, hoặc phần thay đổi từ bản toàn bộ gần nhất đã kiểm. Không chứa mật khẩu, phiên đăng nhập, khóa ghép đôi.
- **Phục hồi** chỉ chạy vào Database còn trống, cùng vai trò, môi trường và cấu trúc. DB01 trước, ghép đôi, rồi DB02. Người dùng cần được đặt mật khẩu mới.
- **Gói lưu trữ** chỉ lấy phiếu mà mọi Revision đã phê duyệt hoặc đã hủy, kèm mọi danh mục, biểu mẫu, tiêu chuẩn phiếu đã dùng. **Gộp gói** dừng và báo khi hai gói có cùng phiếu mà khác nội dung. **Nạp lại** đưa phiếu về đúng Database cũ, giữ mã và UUID, không ghi đè.
- **Trình đọc ngoại tuyến** `docs/reader.html` là một tệp duy nhất, mở thẳng từ ổ đĩa bằng Chrome hoặc Edge, không dùng mạng. Tệp này được dựng từ các tệp trong `docs/`; sửa một trong các tệp đó thì chạy lại `python tools/build_reader.py`.
- Quyền: `core.backup_data` và `iqc.import_archive` (vai trò `QAF_BACKUP`, chỉ giao cho người có `QAF_ADMIN`), `iqc.export_archive` (vai trò `QAF_ARCHIVE`).
