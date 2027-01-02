<h1 align="center">macOS trên Legion Y700 Gen 5</h1>

<p align="center">
  <b>Chạy macOS 27.3 thật trên tablet Snapdragon. Vẫn giữ Android.</b>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-BSD--2--Clause--Patent-blue" alt="License: BSD-2-Clause-Patent"></a>
  <img src="https://img.shields.io/badge/macOS-27.3-black?logo=apple" alt="macOS 27.3">
  <img src="https://img.shields.io/badge/chip-Snapdragon%208%20Elite%20Gen%205-3253DC" alt="Snapdragon 8 Elite Gen 5">
  <a href="https://github.com/sponsors/simonpham"><img src="https://img.shields.io/badge/sponsor-%E2%9D%A4-db61a2" alt="Sponsor"></a>
</p>

<p align="center">
  <a href="README.md">English</a> | Tiếng Việt | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="docs/getting-started.md">Cài đặt</a> · <a href="docs/the-tablet.md">Về máy</a> · <a href="ROADMAP.md">Roadmap</a> · <a href="port/docs">Docs driver</a> · <a href="CONTRIBUTING.md">Đóng góp</a> · <a href="https://lumide.dev">🦊 Lumide</a>
</p>

Chào mọi người 👋

Lenovo Legion Y700 Gen 5 (bản quốc tế là Legion Tab Gen 5, model **TB323FU**, codename **baldur**) có 16 GB RAM, màn hình 165 Hz và một trong những con chip mobile mạnh nhất hiện nay. Mua về thì chỉ chạy được app Android.

Repo này mang **macOS** lên máy.

- 🍎 **macOS thật, không phải máy ảo.** Hệ điều hành và app gốc của Apple, kernel build từ [UniXNU](https://github.com/UniXNU/UniXNU). Metal chạy thẳng trên GPU Adreno 840.
- 🤖 **Vẫn giữ Android.** Bấm **Start macOS** trong KernelSU là vào macOS. Reboot là về lại Android.
- 🔌 **Không cần máy tính để boot.** macOS nằm ở slot thứ hai của máy. Không phải unlock bootloader.
- 🔋 **Mang đi được.** Bấm nút nguồn là khóa máy như gập MacBook. Một phút sau máy sleep, để cả đêm chỉ hao khoảng 1 % pin.

<p align="center">
  <img src="docs/images/about-this-mac.webp" alt="macOS chạy trên tablet: About This Mac hiện Snapdragon 8 Elite Gen 5, phía sau là repo này mở trong Lumide, terminal hiện macOS 27.3" width="820">
</p>

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/photo-about.webp" alt="Cầm tablet trên tay, màn hình chạy macOS và đang mở About This Mac"><br>About This Mac, đã che số serial</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-back.webp" alt="Photo Booth trên tablet đang quay cây ukulele phía sau"><br>Photo Booth, camera sau</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-front.webp" alt="Photo Booth trên tablet đang thấy chính chiếc điện thoại chụp tấm này"><br>Photo Booth, camera trước</td>
  </tr>
</table>

> 🧪 **Tình trạng: đây là dự án cá nhân, mình chỉ test trên ĐÚNG MỘT máy: máy của mình.** Bạn có thể mất sạch dữ liệu trên máy. Đọc kỹ [các rủi ro](docs/getting-started.md#%EF%B8%8F-what-can-go-wrong) trước khi làm.

Docs hiện chỉ có tiếng Anh.

## 🚦 Cái nào chạy, cái nào chưa

Cập nhật: 02/01/2027.

✅ chạy tốt, đã dùng thật hoặc đã test trên máy
🟡 chạy được nhưng còn hạn chế, hoặc chưa test kỹ
❌ không chạy
⬜ chưa test

### Boot và hệ thống

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Boot macOS từ Android | Bấm một cái trong KernelSU, không cần máy tính. Lâu lâu máy tự boot lại thêm một lần |
| ✅ | Reboot về Android | Android vẫn nằm ở slot `b`, không mất gì |
| ✅ | Crash thì tự về Android | Mình cố tình gây crash, về được 14/14 lần |
| ✅ | Bộ nhớ trong | Ghi rồi đọc lại so sánh: 0 lỗi |
| ✅ | Ngày giờ, About This Mac | |
| ✅ | Activity Monitor hiện tải GPU, nhiệt độ | GPU, hai cụm nhân CPU, pin |
| 🟡 | RAM | macOS nhận 12,98 GiB trên 16 |
| 🟡 | Apple Account (Apple ID) | Máy mình đăng nhập được, App Store cài app bình thường. Game Apple Arcade thì mở lên là tự thoát |
| ❌ | Update macOS | ĐỪNG update. Mỗi image chỉ dùng được với đúng một bản build macOS |

### Màn hình và đồ họa

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Hiển thị, độ sáng, độ sáng tự động | |
| ✅ | Xoay màn hình | Lật ngược máy là tự xoay. Muốn xoay dọc thì bật trong Y700.app |
| ✅ | Tần số quét | 60, 90, 120 và 165 Hz, mình đã dùng cả bốn mức |
| ✅ | Metal trên Adreno 840 | Safari, Chrome, [Lumide](https://lumide.dev). WebGL: qua 96/96 bài test. Khử răng cưa (MSAA) chạy đúng 630/630 trường hợp |
| ✅ | OpenGL | Render bằng GPU, qua đủ 18 bài test |
| 🟡 | Chơi game | Một game 3D viết bằng Flutter chạy 90-95 FPS ở chất lượng cao nhất, SuperTuxKart (OpenGL) chạy 87 FPS. 29/30 demo chính thức của Godot 4 lên hình giống trên Mac. Tiếp theo là Steam và các engine lớn khác |
| ✅ | Tự phục hồi khi GPU bị treo | Desktop và app đang mở vẫn còn nguyên |
| 🟡 | Tính năng đồ họa nâng cao | Chưa có mesh shader, tessellation và indirect command buffer |
| 🟡 | Phim HDR | Xem được. Màu chuẩn chưa thì mình chưa đánh giá |
| 🟡 | Nhận diện chữ trong ảnh | Chạy được, bằng CPU |
| ❌ | True Tone | |
| ❌ | Neural Engine | Máy không có Neural Engine cho macOS dùng |

### Cảm ứng, bàn phím, nút bấm

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Cảm ứng đa điểm, đủ mười ngón | Wake máy xong vẫn nhận bình thường |
| ✅ | Bàn phím ảo, có rung | |
| ✅ | Bàn phím Bluetooth | |
| ✅ | Nút nguồn, nút âm lượng | Nhấn giữ nút nguồn để hiện Restart và Shut Down |
| 🟡 | Cảm ứng lúc cắm sạc | Có tùy chọn trong "Try Out" để đỡ hơn, chưa test |
| 🟡 | Bao da nam châm | Làm xong rồi, chưa thử với bao da thật |
| ⬜ | Bút cảm ứng | Có driver rồi, đang tắt |

### Âm thanh, video, camera

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Cả hai loa | Nhỏ hơn bên Android, mình cố ý để vậy |
| ✅ | Xem YouTube và phim bằng giải mã phần cứng | H.264, HEVC, VP9 và AV1, tối đa 4K, tám video cùng lúc |
| ✅ | Camera trước, camera sau, chụp ảnh | |
| 🟡 | Quay video bằng Photo Booth | Đã fix trong driver, mình chưa thử lại |
| 🟡 | Giải mã phần cứng trong Firefox và app từ App Store | Test thì qua, cần thử với phim thật |
| 🟡 | Micro | Thu âm được, chưa ai đánh giá chất lượng |
| ✅ | Xuất video (encode) | Encode phần cứng H.264 và HEVC: 1080p khoảng 190 fps, 4K từ 73 đến 83 fps. Mỗi khung hình tốn ít điện hơn CPU khoảng 13 lần. HandBrake tự nhận encoder này |
| ❌ | Phim có DRM (Apple TV và tương tự) | |
| ⬜ | Đèn pin, vòng đèn LED | Đèn pin làm xong nhưng đang tắt, vòng LED thì chờ code của người khác |

### Kết nối không dây

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Wi-Fi | Rớt mạng thì tự kết nối lại, kể cả khi chip Wi-Fi bị crash |
| ✅ | Bluetooth | |
| ✅ | Tai nghe Bluetooth | Mình dùng thật rồi |
| ✅ | AirDrop | 0,4 giây là thấy nhau. Nhận 10,9 Mbit/s, gửi chỉ được 3,7 do firmware giới hạn |
| 🟡 | AirDrop với iPhone | Tốc độ mới này chỉ mới đo với máy Mac |
| ❌ | NFC | Chưa có driver |
| ⬜ | Thư mục chia sẻ qua mạng | |

### Cổng kết nối và màn hình ngoài

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Màn hình 4K 60 Hz | |
| ✅ | Tắt màn hình tablet, dùng tiếp trên màn hình ngoài | Bấm nút nguồn |
| ✅ | Cắm cáp USB vào máy Mac | Có mạng và xem được log kernel, không cần Wi-Fi |
| 🟡 | Phím, chuột, hub USB | Cổng bên hông chạy được. Cổng dưới mới hỗ trợ, cần test thêm |
| 🟡 | Xuất màn hình ngoài không phải copy từng frame | Máy mát hơn, chưa test với màn hình thật |
| 🟡 | Chuột trên màn hình ngoài | Kéo cửa sổ có lúc bị giật |
| ⬜ | Màn hình trên 60 Hz, xuất tiếng qua màn hình | |
| ⬜ | Thẻ microSD | |

### Pin và nhiệt độ

| | Tính năng | Ghi chú |
|---|---|---|
| ✅ | Sạc, mức pin, bảo vệ quá nhiệt | |
| ✅ | Bấm nút nguồn như gập MacBook | Khóa máy ngay, một phút sau thì sleep. Hôm đầu tiên tắt màn hình vẫn ăn 3,7 W |
| ✅ | Sleep thật | Cả con chip cùng sleep, bấm nút nguồn là wake. Đêm đầu tiên chỉ hao khoảng 1 % pin: sleep 7 tiếng 31 phút trong 7 tiếng 33 phút. Đo lúc cắm cáp là 0,16 W, còn Android là 0,09 W. Đang dùng USB hoặc đang phát nhạc thì máy không sleep |
| 🟡 | Bỏ balo qua đêm | Chưa test |
| 🟡 | Giới hạn sạc 80 % | Chưa theo dõi trọn một lần sạc |
| 🟡 | Nhiệt độ khi dùng | Mát hơn hôm đầu nhiều. Bật màn hình để không, độ sáng thấp nhất: 2,2 W |

Mỗi driver có một trang riêng trong [`port/docs`](port/docs), ghi lại nguyên nhân và số đo. Sắp tới làm gì thì xem [roadmap](ROADMAP.md).

## 📦 Cài đặt

Làm theo [docs/getting-started.md](docs/getting-started.md). Cần khoảng một buổi tối và 100 GB trống trên máy Mac.

Không có image build sẵn để tải, sau này cũng không. Image có chứa file của Apple và Lenovo nên mình không được share. Lúc build, các file đó được lấy từ server của Apple và từ CHÍNH máy của bạn.

## 🧭 Quá trình boot

```text
Android (slot b) ── Start macOS ──▶ slot a, chỉ boot MỘT lần
                                      │
                                      ├─ UEFI (Mu-Silicium)
                                      ├─ UniXNU: kernel của Apple, thêm patch và driver của tụi mình
                                      └─ macOS 27.3, là một file nằm trong phân vùng data của Android
reboot hoặc crash ────────────────▶ Android (slot b)
```

Slot `a` chỉ được boot thử một lần. macOS có bị gì thì lần sau máy vẫn vào Android.

## 🗂️ Trong repo có gì

| Thư mục | Nội dung |
|---|---|
| [`port/`](port) | Bản port: patch kernel, driver, patch cho driver GPU và phần build |
| [`start-macos/`](start-macos) | Module KernelSU có nút **Start macOS** |
| [`tools/slot-a.sh`](tools/slot-a.sh) | Kiểm tra máy, flash image vào slot `a`, và gỡ ra khi cần |
| [`tools/live/`](tools/live) | Đồ nghề mình dùng để test khi máy đang chạy: điện năng, wake, phim, đồ họa, sleep |
| [`tools/`](tools) | Các tool test nhỏ, mỗi cái một thư mục |
| [`docs/`](docs) | Hướng dẫn cài và những gì mình biết về máy |

## 🙏 Cảm ơn

- [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos): bản port gốc mà repo này làm tiếp, giữ đủ lịch sử commit. Mình fix được gì cũng gửi ngược về bên đó.
- [UniXNU](https://github.com/UniXNU/UniXNU), UniXNU-sheng và [NativeMetal](https://github.com/UniXNU/NativeMetal): nền tảng của tất cả.
- [MiaM1ku/Y700-5th-Gen-macOS](https://github.com/MiaM1ku/Y700-5th-Gen-macOS): cũng chạy macOS trên đúng máy này nhưng theo cách riêng. Hai bên share fix cho nhau.
- [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) và [LTBox](https://github.com/miner7222/LTBox): nhờ họ mà máy này mới vọc được.

Những người còn lại được ghi theo từng file trong [THIRD_PARTY.md](THIRD_PARTY.md).

## 📄 License

[BSD-2-Clause-Patent](LICENSE), trừ những file có ghi khác. macOS là của Apple, firmware là của Lenovo và Qualcomm. Repo không chứa file nào của họ.

## Happy Coding 🦊
