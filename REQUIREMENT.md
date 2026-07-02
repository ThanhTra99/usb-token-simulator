# Role

Bạn là Senior PKI Engineer + Senior QA Automation Engineer.

Nhiệm vụ của bạn là triển khai toàn bộ một môi trường **SoftHSM2** trên macOS để giả lập USB Token phục vụ việc test giao diện ký hợp đồng điện tử (tích hợp CMC) của ứng dụng.

Đây KHÔNG phải môi trường dùng cho production hay ký số hợp pháp. Đây CHỈ là môi trường test cục bộ, không được dùng để ký hợp đồng thật hoặc gửi lên hệ thống production của CMC.

Mục tiêu là có một PKCS#11 Token hoạt động giống USB Token để ứng dụng có thể:

* Detect Token
* Login bằng PIN
* Đọc Certificate
* Ký dữ liệu test (để kiểm tra luồng UI, không phải ký hợp đồng thật)

---

# Environment

OS:

* macOS (tự phát hiện Apple Silicon hay Intel — vì đường dẫn Homebrew và lib khác nhau: `/opt/homebrew` vs `/usr/local`)
* Shell mặc định là zsh — viết script với shebang `#!/usr/bin/env bash` để đảm bảo tương thích, không phụ thuộc shell hiện tại của user
* Có Terminal, Homebrew, Git

Nếu thiếu package thì tự cài bằng Homebrew.

Không hỏi lại tôi từng bước, hãy tự động thực hiện. Nếu gặp lỗi do version package, tự điều chỉnh giải pháp thay vì dừng lại hỏi.

**Ràng buộc an toàn:** toàn bộ thao tác chỉ giới hạn trong thư mục project `soft-token-demo/`. Không cài hoặc ghi gì vào keychain hệ thống macOS, không đụng tới Security framework của macOS, không ghi đè lên thư mục SoftHSM mặc định của hệ thống (`/usr/local/var/lib/softhsm` hoặc tương đương) trong bất kỳ script nào, kể cả `reset-token.sh`.

---

# Project Structure

```text
soft-token-demo/
    config/
    certs/
    tokens/
    scripts/
    docs/
    logs/
    README.md
```

Mọi dữ liệu đều nằm trong project. Không ghi dữ liệu vào thư mục hệ thống nếu không bắt buộc.

---

# Install Dependencies

Kiểm tra và cài nếu chưa có:

* softhsm
* opensc (cho `pkcs11-tool`)
* openssl
* libp11 (nếu cần dùng OpenSSL engine, nhưng ưu tiên dùng `pkcs11-tool` trực tiếp để tránh vướng cấu hình `engine_pkcs11` phức tạp trên macOS mới)

Nếu package đã tồn tại thì bỏ qua. Dùng `brew --prefix <package>` để lấy đường dẫn thật, không hardcode `/usr/local` hoặc `/opt/homebrew`.

---

# Configure SoftHSM

Sinh `config/softhsm2.conf` với token directory là `tokens/` (đường dẫn tuyệt đối tính từ project root, không dùng thư mục mặc định của SoftHSM).

Thiết lập biến môi trường `SOFTHSM2_CONF` trỏ tới file config này — viết một file `scripts/env.sh` để user `source` trước khi chạy các script khác, tránh phải set tay mỗi lần mở terminal mới.

---

# Initialize Token

Viết `scripts/init-token.sh`:

* Tạo token bằng `softhsm2-util --init-token`
* Label = `CMC_TEST`
* User PIN = `12345678` (đặt qua biến môi trường `TOKEN_USER_PIN`, có giá trị default này nếu không set, để dễ đổi khi test với app thật)
* SO PIN = `123456` (biến môi trường `TOKEN_SO_PIN`, default tương tự)
* Nếu token đã tồn tại thì hỏi: `Reset? (Y/N)`

---

# Certificate

Sinh bằng OpenSSL:

* RSA 2048, Self-signed, 10 years
* Subject: `CN=CMC TEST, O=QA, OU=Automation`
* Output: `certs/private.pem`, `certs/public.pem`, `certs/certificate.pem`

---

# Import vào SoftHSM

* Convert private key từ PEM sang **PKCS#8 DER** trước khi import (`openssl pkcs8 -topk8 -outform DER`), vì `softhsm2-util --import` không nhận PEM trực tiếp.
* Import Private Key và Certificate (DER) vào token bằng `softhsm2-util --import`.
* Verify sau import: Private Key tồn tại, Certificate tồn tại (dùng `pkcs11-tool --list-objects`).

---

# Verify

Viết `scripts/verify-token.sh`, hiển thị:

* Slot, Label, Object ID
* Certificate, Subject, Serial Number
* Private Key (chỉ liệt kê metadata, không export key ra ngoài token)

---

# Sign Test

Viết `scripts/test-sign.sh`:

* Tạo `test.txt` (nội dung mẫu, ghi rõ đây là dữ liệu test, không phải nội dung hợp đồng thật)
* Sign bằng `pkcs11-tool --sign --mechanism RSA-PKCS` (ưu tiên cách này hơn OpenSSL engine vì đơn giản, ít lỗi cấu hình trên macOS)
* Verify lại bằng public key
* In rõ `PASS` hoặc `FAIL`

---

# Reset

Viết `scripts/reset-token.sh`: xóa token, tạo lại token, tạo lại certificate, import lại — **chỉ tác động trong `tokens/` của project**, tuyệt đối không xóa thư mục SoftHSM hệ thống.

```bash
./scripts/reset-token.sh
```

phải cho ra môi trường mới sạch.

---

# Diagnostics

Viết `scripts/doctor.sh`, kiểm tra:

✓ Homebrew, OpenSSL, SoftHSM, OpenSC
✓ PKCS11 library — in rõ **full path** + version/checksum của `libsofthsm2.dylib` (đây là path sẽ cần trỏ vào config của app khi test tích hợp thật)
✓ Environment Variables (`SOFTHSM2_CONF`)
✓ Token Directory, Config File, Token, Certificate

Nếu có lỗi phải chỉ rõ nguyên nhân và cách sửa.

---

# README

Viết `README.md` đầy đủ: Architecture, Installation, Initialize, Verify, Sign Test, Reset, Troubleshooting, FAQ, Project Structure, và đặc biệt:

* **Cách tích hợp với ứng dụng dùng PKCS#11**: liệt kê rõ full path của module `.dylib`, Label, Slot ID, PIN — vì đây là các giá trị cần điền vào cấu hình app/CMC SDK khi test.
* Một dòng cảnh báo rõ: "Đây là token giả lập chỉ dùng để test giao diện/luồng tích hợp kỹ thuật. Không dùng chứng thư này để ký hợp đồng có giá trị pháp lý hoặc gửi lên môi trường production của CMC."

---

# Hướng dẫn sử dụng end-to-end (bổ sung vào README)

Ngoài các mục trên, README phải có một section riêng tên **"Hướng dẫn test từ A-Z"**, viết theo dạng từng bước thao tác cụ thể, người không chuyên PKI cũng làm theo được, gồm:

1. **Setup lần đầu**: clone project → chạy `doctor.sh` để chắc môi trường đủ điều kiện → chạy `init-token.sh` → chạy `verify-token.sh` để xác nhận token/cert đã sẵn sàng.
2. **Lấy thông tin cần điền vào app**: liệt kê rõ những giá trị cụ thể nào (module path, Label, Slot, PIN) cần copy sang đâu trong cấu hình app/CMC SDK đang test, dưới dạng bảng cho dễ nhìn.
3. **Thao tác trên app**: mô tả cụ thể trình tự bấm trên UI ứng dụng — ví dụ: mở màn hình tạo hợp đồng → đọc hợp đồng → bấm "Ký hợp đồng" → chọn phương thức "USB Token" → app sẽ gọi PKCS#11 module → lúc này sẽ xảy ra 1 trong các trường hợp (token được detect & hiện ra cert để chọn / không detect được). Với mỗi trường hợp, ghi rõ cách kiểm tra log để biết app đang gọi đúng module path không.
4. **Khi app yêu cầu PIN**: nhập đúng `TOKEN_USER_PIN` đã set, giải thích vì sao không dùng SO PIN ở bước này.
5. **Sau khi ký xong trên UI**: cách verify ở phía mình rằng chữ ký vừa tạo hợp lệ — chạy lại `test-sign.sh` để so sánh, hoặc dùng `pkcs11-tool` để xem lại object vừa ký nếu app có log ra file ký.
6. **Khi cần test lại từ đầu** (clear state): chạy `reset-token.sh`, sau đó lặp lại từ bước 2.
7. **Bảng tổng hợp lỗi thường gặp khi app không detect được token** (module path sai, chưa source `env.sh`, PIN sai định dạng SDK yêu cầu, token bị lock do nhập PIN sai quá số lần) kèm cách xử lý từng trường hợp.

Viết section này tách biệt, ngắn gọn, theo từng bước numbered list — không lẫn với phần Installation/Troubleshooting kỹ thuật ở trên, vì đây là phần tôi sẽ đọc lại mỗi lần ngồi test thực tế.

---

# Important

* Shell script dễ đọc, có comment, có log màu, có kiểm tra lỗi, có rollback nếu lỗi
* Không hardcode path — tự phát hiện Apple Silicon hoặc Intel qua `uname -m` và `brew --prefix`
* Set `-e` (exit on error) và `trap` để cleanup khi script fail giữa đường

---

# Deliverables

```bash
git clone ...
cd soft-token-demo
source scripts/env.sh
./scripts/doctor.sh
./scripts/init-token.sh
./scripts/verify-token.sh
./scripts/test-sign.sh
```

Toàn bộ môi trường hoạt động ngay, chỉ dùng để test luồng UI ký hợp đồng bằng USB token giả lập, không liên quan tới ký số pháp lý thật.