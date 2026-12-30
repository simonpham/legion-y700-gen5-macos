<h1 align="center">macOS trên Legion Y700 Gen 5</h1>

<p align="center">
  <b>macOS 27.3 thật trên máy tính bảng Snapdragon. Android vẫn còn nguyên.</b>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-BSD--2--Clause--Patent-blue" alt="Giấy phép: BSD-2-Clause-Patent"></a>
  <img src="https://img.shields.io/badge/macOS-27.3-black?logo=apple" alt="macOS 27.3">
  <img src="https://img.shields.io/badge/chip-Snapdragon%208%20Elite%20Gen%205-3253DC" alt="Snapdragon 8 Elite Gen 5">
  <a href="https://github.com/sponsors/simonpham"><img src="https://img.shields.io/badge/sponsor-%E2%9D%A4-db61a2" alt="Ủng hộ"></a>
</p>

<p align="center">
  <a href="README.md">English</a> | Tiếng Việt | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="docs/getting-started.md">Bắt đầu</a> · <a href="docs/the-tablet.md">Chiếc máy</a> · <a href="ROADMAP.md">Lộ trình</a> · <a href="port/docs">Tài liệu driver</a> · <a href="CONTRIBUTING.md">Đóng góp</a> · <a href="https://lumide.dev">🦊 Lumide</a>
</p>

Chào mọi người 👋

Lenovo Legion Y700 Gen 5 (bản quốc tế tên là Legion Tab Gen 5, model **TB323FU**, tên mã **baldur**) có 16 GB RAM, màn hình 165 Hz và một trong những con chip di động nhanh nhất hiện nay. Mua về, máy chỉ chạy ứng dụng điện thoại.

Repo này đưa **macOS** lên máy.

- 🍎 **macOS thật, không phải máy ảo.** Hệ điều hành và ứng dụng của chính Apple, chạy trên kernel build bằng [UniXNU](https://github.com/UniXNU/UniXNU). Metal chạy trên Adreno 840.
- 🤖 **Android vẫn còn đó.** Chạm **Start macOS** trong KernelSU là vào macOS. Khởi động lại là về Android.
- 🔌 **Không cần máy tính để khởi động.** macOS nằm ở slot khởi động thứ hai của máy. Bootloader vẫn khóa.
- 🔋 **Làm ra để mang theo.** Nhấn nút nguồn là máy khóa như khi gập laptop, chỉ tốn khoảng 0,6 W.

<p align="center">
  <img src="docs/images/about-this-mac.webp" alt="macOS trên máy tính bảng: About This Mac ghi Snapdragon 8 Elite Gen 5, phía sau là repo này đang mở trong Lumide, với terminal ghi macOS 27.3" width="820">
</p>

> 🧪 **Hiện trạng: đây là dự án làm lúc rảnh, và mình chỉ thử trên MỘT chiếc máy: máy của mình.** Nó có thể xóa sạch máy của bạn. Hãy đọc [những gì có thể hỏng](docs/getting-started.md#%EF%B8%8F-what-can-go-wrong) trước.

Các tài liệu trong link hiện chỉ có tiếng Anh.

## 🚦 Cái gì chạy, cái gì chưa

Cập nhật lần cuối: 30 tháng 12 năm 2026.

✅ chạy được, đã dùng tay hoặc đã qua bài test trên máy
🟡 chạy được nhưng có điểm trừ, hoặc chưa kiểm tra hết
❌ không chạy
⬜ chưa thử bao giờ

### Khởi động và hệ thống

| | Phần | Nên biết |
|---|---|---|
| ✅ | Khởi động macOS từ Android | Một chạm trong KernelSU, không cần máy tính. Thỉnh thoảng máy tự khởi động thêm một lần nữa |
| ✅ | Khởi động lại về Android | Android vẫn ở slot `b`, không mất gì cả |
| ✅ | Tự về Android sau khi crash | Đúng cả 14 trên 14 lần mình cố tình làm crash |
| ✅ | Bộ nhớ lưu trữ | Ghi vào, đọc lại rồi so sánh: 0 lỗi |
| ✅ | Ngày giờ, About This Mac | |
| ✅ | Activity Monitor có tải đồ họa, nhiệt độ | Chip đồ họa, cả hai cụm nhân CPU, pin |
| 🟡 | RAM | macOS nhận 12,98 GiB trong số 16 |
| 🟡 | Tài khoản Apple | Chạy trên máy của tác giả đầu tiên của bản port, chưa kiểm tra trên máy mình |
| ❌ | Cập nhật macOS | ĐỪNG BAO GIỜ cài. Mỗi image chỉ khớp với đúng một bản build macOS |

### Màn hình và đồ họa

| | Phần | Nên biết |
|---|---|---|
| ✅ | Hiển thị, độ sáng, tự chỉnh độ sáng | |
| ✅ | Xoay màn hình | Tự lật ngược khi bạn xoay máy. Xoay dọc cũng được, nếu bạn bật trong Y700.app |
| ✅ | Tần số quét | 60, 90, 120 và 165 Hz, mình đã dùng cả bốn |
| ✅ | Metal trên Adreno 840 | Safari, Chrome, [Lumide](https://lumide.dev). WebGL: đúng 96 trên 96 bài test vẽ |
| ✅ | Tự phục hồi khi chip đồ họa bị treo | Desktop và mọi chương trình vẫn còn nguyên |
| 🟡 | Chương trình đồ họa đặc biệt | Còn thiếu mesh shader, tessellation và indirect command buffer |
| 🟡 | Phim HDR | Xem được. Màu có đúng không thì mình chưa đánh giá |
| 🟡 | Nhận dạng chữ trong ảnh | Chạy được, bằng CPU |
| ❌ | True Tone | |
| ❌ | Neural Engine | Máy này không có Neural Engine cho macOS |
| 🟡 | OpenGL | Chạy được, nhưng CPU phải vẽ nên chậm. Đường nhanh qua chip đồ họa đã làm xong, đang chờ thử trên máy |

### Cảm ứng, bàn phím, nút bấm

| | Phần | Nên biết |
|---|---|---|
| ✅ | Cảm ứng mười ngón | Sau mỗi lần mở máy cũng vậy |
| ✅ | Bàn phím ảo, có rung | |
| ✅ | Bàn phím Bluetooth | |
| ✅ | Nút nguồn và nút âm lượng | Nhấn giữ nút nguồn sẽ hiện Restart và Shut Down |
| 🟡 | Cảm ứng khi đang sạc | Có một công tắc trong "Try Out" để cải thiện, chưa kiểm tra |
| 🟡 | Bao da nam châm | Đã làm, chưa thử với bao da thật |
| ⬜ | Bút | Có driver rồi, đang tắt |

### Âm thanh, video, camera

| | Phần | Nên biết |
|---|---|---|
| ✅ | Cả hai loa | Nhỏ hơn trên Android, mình cố ý để vậy |
| ✅ | YouTube và phim giải mã bằng chip video | H.264, HEVC, VP9 và AV1 tới 4K, tám video cùng lúc |
| ✅ | Camera trước và sau, chụp ảnh | |
| 🟡 | Quay phim trong Photo Booth | Đã sửa trong driver, chưa kiểm tra bằng tay |
| 🟡 | Firefox và ứng dụng App Store dùng chip video | Qua bài test, cần thử với phim thật |
| 🟡 | Micro | Thu được tiếng. Chưa ai đánh giá chất lượng |
| 🟡 | Xuất video (encode) | Bằng CPU, bộ encode của chip đang tắt |
| ❌ | Phim có bảo vệ bản quyền (Apple TV và tương tự) | |
| ⬜ | Đèn pin, vòng đèn | Đèn pin đã làm nhưng đang tắt, vòng đèn phải chờ code của người khác |

### Không dây

| | Phần | Nên biết |
|---|---|---|
| ✅ | Wi-Fi | Tự kết nối lại, kể cả sau khi chip Wi-Fi bị crash |
| ✅ | Bluetooth | |
| ✅ | Tai nghe Bluetooth | Mình đã dùng thật |
| ✅ | AirDrop | Tìm thấy sau 0,4 giây. Nhận 10,9 Mbit/s, gửi chỉ 3,7: giới hạn của firmware |
| 🟡 | AirDrop với iPhone | Tốc độ mới chỉ được đo với máy Mac |
| ❌ | NFC | Chưa có driver |
| ⬜ | Ổ đĩa mạng | |

### Cổng kết nối và màn hình ngoài

| | Phần | Nên biết |
|---|---|---|
| ✅ | Màn hình 4K ở 60 Hz | |
| ✅ | Tắt màn hình máy, làm việc tiếp trên màn hình ngoài | Nhấn nút nguồn |
| ✅ | Cáp USB nối với máy Mac | Có mạng và log của kernel, không cần Wi-Fi |
| 🟡 | Bàn phím, chuột, hub USB | Chạy ở cổng bên cạnh. Cổng dưới mới làm, cần kiểm tra |
| 🟡 | Màn hình ngoài không phải chép từng khung hình | Mát hơn, chưa thử với màn hình thật |
| 🟡 | Chuột trên màn hình ngoài | Kéo cửa sổ có thể bị giật |
| ⬜ | Màn hình trên 60 Hz, âm thanh qua màn hình | |
| ⬜ | microSD | |

### Pin và nhiệt

| | Phần | Nên biết |
|---|---|---|
| ✅ | Sạc, mức pin, bảo vệ quá nhiệt | |
| ✅ | Nút nguồn như gập laptop | Khóa ngay và tốn khoảng 0,6 W. Ngày đầu tiên là 3,7 W |
| 🟡 | Ngủ thật | macOS tự ngủ, mỗi lần 15 phút, rồi tự dậy. Tốn 0,6 W, khoảng 14 % pin trong 8 giờ. Mình muốn chưa tới một nửa số đó. Mặc định đang tắt |
| 🟡 | Một đêm trong túi | Chưa thử |
| 🟡 | Giới hạn sạc 80 % | Chưa theo dõi trọn một lần sạc |
| 🟡 | Nhiệt khi dùng | Mát hơn ngày đầu nhiều. Màn hình bật, không làm gì, độ sáng thấp nhất: 2,2 W |

Mỗi driver có trang riêng trong [`port/docs`](port/docs), ghi rõ nguyên nhân và số đo. Những việc sắp làm nằm trong [lộ trình](ROADMAP.md).

## 📦 Bắt đầu

Hướng dẫn chuẩn là [docs/getting-started.md](docs/getting-started.md). Hãy dành ra một buổi tối và khoảng 100 GB trống trên máy Mac.

Không có image làm sẵn để tải về, và sau này cũng không. Image đó sẽ chứa file của Apple và Lenovo, mình không được phép chia sẻ. Quá trình build lấy chúng từ server của Apple và từ CHÍNH máy của bạn.

## 🧭 Máy khởi động thế nào

```text
Android (slot b) ── Start macOS ──▶ slot a, cho MỘT lần khởi động
                                      │
                                      ├─ UEFI (Mu-Silicium)
                                      ├─ UniXNU: kernel của Apple, patch và driver của bọn mình
                                      └─ macOS 27.3, từ một file trên phân vùng data của Android
khởi động lại, hoặc crash ────────▶ Android (slot b)
```

Slot `a` chỉ được thử một lần. Trong macOS có chuyện gì đi nữa, lần khởi động sau vẫn là Android.

## 🗂️ Bên trong có gì

| Thư mục | Là gì |
|---|---|
| [`port/`](port) | Chính bản port: patch cho kernel, driver, patch cho driver đồ họa và phần build |
| [`start-macos/`](start-macos) | Module KernelSU có nút **Start macOS** |
| [`tools/slot-a.sh`](tools/slot-a.sh) | Kiểm tra máy, ghi image vào slot `a`, và gỡ ra lại |
| [`tools/live/`](tools/live) | Bộ công cụ mình dùng để test khi máy đang chạy: điện năng, số lần đánh thức, phim, đồ họa, ngủ |
| [`tools/`](tools) | Các chương trình test nhỏ, mỗi cái một thư mục |
| [`docs/`](docs) | Hướng dẫn và những gì mình biết về chiếc máy |

## 🙏 Đứng trên vai người khác

- [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos) là bản port mà repo này phát triển từ đó, có đủ lịch sử trong đây. Các bản sửa của mình cũng được gửi ngược về đó.
- [UniXNU](https://github.com/UniXNU/UniXNU), UniXNU-sheng và [NativeMetal](https://github.com/UniXNU/NativeMetal) là nền móng của tất cả.
- [MiaM1ku/Y700-5th-Gen-macOS](https://github.com/MiaM1ku/Y700-5th-Gen-macOS) chạy macOS trên cùng chiếc máy theo cách riêng. Hai bên trao đổi bản sửa với nhau.
- [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) và [LTBox](https://github.com/miner7222/LTBox) đã giúp mở chiếc máy này ra.

Tất cả những người còn lại, theo từng file, nằm trong [THIRD_PARTY.md](THIRD_PARTY.md).

## 📄 Giấy phép

[BSD-2-Clause-Patent](LICENSE), trừ những file ghi khác. macOS thuộc về Apple, firmware thuộc về Lenovo và Qualcomm. Repo này không chứa thứ gì của họ.

## Happy Coding 🦊
