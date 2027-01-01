<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="Biểu tượng Quorum">

# Quorum

**Ghi âm cuộc họp, chép lời và viết biên bản ngay trên máy Mac của bạn.**<br>
Không có bot nào vào cuộc gọi.

[![Bản mới nhất](https://img.shields.io/github/v/release/zt-hky/quorum?label=release&color=5b4fe0)](https://github.com/zt-hky/quorum/releases/latest)
![macOS 14.4 trở lên](https://img.shields.io/badge/macOS-14.4%2B-555)
![Chip Apple](https://img.shields.io/badge/Apple%20Silicon-M1%20or%20later-555)
[![Giấy phép MIT](https://img.shields.io/badge/license-MIT-555)](LICENSE)

[Trang web](https://quorum.agentbox.io.vn/vi/) · [Cài đặt](#cài-đặt) · [Tài liệu (tiếng Anh)](docs/README.md) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/minutes-vi-dark.png">
  <img src="docs/images/minutes-vi.png" alt="Biên bản cuộc họp trong Quorum: tóm tắt, quyết định, việc cần làm và điểm chưa chốt, mỗi mục có mốc thời gian" width="900">
</picture>

</div>

## Cài đặt

Cần máy Mac dùng chip Apple (M1 trở lên) chạy macOS 14.4 (Sonoma) trở lên. Dán dòng sau vào Terminal; muốn cập nhật Quorum, bạn chạy lại đúng dòng này:

```bash
curl -fsSL https://quorum.agentbox.io.vn/install.sh | bash
```

[Script](https://quorum.agentbox.io.vn/install.sh) tải bản mới nhất, kiểm tra checksum rồi đặt ứng dụng vào Applications. Ứng dụng không có chữ ký Apple Developer, nên bản [Quorum.dmg](https://github.com/zt-hky/quorum/releases/latest/download/Quorum.dmg) tải qua trình duyệt sẽ bị macOS chặn cho đến khi bạn bấm **Open Anyway** (Vẫn mở) trong System Settings → Privacy & Security.

## Quorum làm được gì

### Trong cuộc gọi

- **Nhận ra cuộc gọi.** Một thẻ nhỏ hiện lên khi ứng dụng hoặc tab trình duyệt bắt đầu cuộc gọi (Meet, Teams, Zoom, Slack, FaceTime, Zalo…). Bấm để ghi hoặc nhấn ⌃⌥R ở bất kỳ đâu.
- **Không làm phiền.** Một thanh nhỏ hiện thời gian và tiếng của hai phía. Quorum tự dừng ghi khi cuộc gọi đã kết thúc và không còn ai nói.
- **Xem trực tiếp trên thanh menu.** Bấm biểu tượng để xem thời gian, tiếng của hai phía, lời đang nói và thêm ghi chú.
- **Ghi hai đường tiếng riêng.** Micrô của bạn và tiếng của những người còn lại được ghi tách biệt, nên Quorum luôn biết câu nào là của bạn.
- **Biết ai đang nói** trong Google Meet, Teams và Zoom trên trình duyệt, nếu cài thêm tiện ích trình duyệt.
- **Tự ghi** cuộc gọi trên dịch vụ bạn chọn: một công tắc cho Google Meet, quy tắc riêng cho từng dịch vụ khác.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-vi-dark.png">
  <img src="docs/images/panel-vi.png" alt="Khung ghi nổi: phụ đề trực tiếp, thẻ mời ghi, thanh ghi và câu hỏi khi cuộc họp kết thúc" width="900">
</picture>

### Bản chép lời

- **Chạy theo tiếng như lời bài hát.** Câu đang nói được tô sáng và luôn ở trong tầm nhìn. Bấm một câu để tới đó, nhấp đúp để sửa; dải màu ở mép phải cho biết ai nói ở đâu.
- **Tiếng Việt xen tiếng Anh.** Âm thanh được cắt ở mỗi quãng nghỉ, vì mỗi đoạn mô hình chỉ viết một ngôn ngữ.
- **Nhớ người nói.** Đặt tên một giọng một lần; các cuộc họp sau tự gắn đúng tên. Khi chưa chắc, Quorum hỏi lại. Cài đặt → Giọng nói liệt kê tất cả.
- **Nhớ từ của bạn.** Quorum gom tên riêng và thuật ngữ từ các cuộc họp, nhận ra chúng cả theo cách đọc, và học dần những kiểu nghe nhầm.
- **Phụ đề trực tiếp**: chữ hiện ra ngay khi đang nói, nếu bạn bật.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/transcript-vi-dark.png">
  <img src="docs/images/transcript-vi.png" alt="Bản chép lời có tên từng người nói và mốc thời gian của mỗi lượt" width="900">
</picture>

### Biên bản

- **Tự viết** sau mỗi cuộc họp, ngay trên máy này. Quorum không bao giờ viết lúc bạn đang trong cuộc gọi khác.
- **Đúng loại họp.** 1:1, họp nhanh hằng ngày, phỏng vấn, bài giảng hoặc theo yêu cầu của bạn.
- **So sánh công bằng.** Chạy nhiều AI chép lời hoặc viết biên bản, chỉ xem chỗ khác nhau và chọn trước khi tên được tiết lộ.
- **Soạn thảo như Apple Notes:** đề mục, việc cần làm, bảng, menu "/" và gõ Markdown, giữ nguyên khi xuất tệp.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/inspector-vi-dark.png">
  <img src="docs/images/inspector-vi.png" alt="Khung thông tin: người nói và tỷ lệ thời lượng, từ khóa, các bản và tệp" width="900">
</picture>

### Sau cuộc họp

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-vi-dark.png">
  <img src="docs/images/home-vi.png" alt="Trang chủ: các việc chưa xong và những cuộc họp gần đây" width="900">
</picture>

- **Nhắc việc còn lại.** Trang chủ liệt kê các việc chưa xong của những cuộc họp gần đây để bạn đánh dấu ngay tại đó.
- **Bổ sung cho bản ghi cũ.** Ghi tiếp, thêm tệp âm thanh hoặc gộp nhiều bản ghi thành một.
- **Gửi đi** đến Notion, Ghi chú của Apple, Lời nhắc của Apple, thư mục Markdown (Obsidian), yêu cầu API tùy chỉnh hoặc lệnh shell; hoặc sao chép giữ nguyên định dạng, xuất tệp, soạn email nháp.
- **Nhận cả tệp có sẵn.** Nhập tệp âm thanh hoặc video, Quorum xử lý như một cuộc họp.
- **Trả lời ứng dụng AI của bạn.** [Máy chủ MCP](docs/mcp.md) chỉ đọc cho phép Claude và các ứng dụng khác tìm trong các cuộc họp cũ.
- **Giao diện tiếng Việt và tiếng Anh**, đổi ngay trong ứng dụng bất cứ lúc nào.

## Quyền riêng tư

Mọi thứ chạy trên máy Mac, trừ khi bạn chọn khác. Âm thanh hay văn bản chỉ rời máy đến các AI trực tuyến và nơi nhận mà bạn bật, bằng API key của chính bạn.

Công tắc **Không có gì rời khỏi máy này** (Cài đặt → Chia sẻ) chặn mọi yêu cầu và lượt chuyển giao ra ngoài máy; nhật ký ngay bên dưới ghi lại những gì đã gửi đi, không bao giờ kèm nội dung. [Chi tiết (tiếng Anh)](docs/privacy.md)

## Bắt đầu nhanh

1. Cài và mở Quorum. Thử âm thanh, tải mô hình hoặc dùng API key của bạn.
2. Vào cuộc gọi rồi bấm **Ghi** trên thẻ hoặc nhấn ⌃⌥R.
3. Họp xong, biên bản được viết. Đọc, sửa rồi gửi đi.

Xem thêm [Bắt đầu](docs/getting-started.md) và [Xử lý sự cố](docs/troubleshooting.md) (tiếng Anh).

## Tài liệu

Tài liệu chi tiết viết bằng tiếng Anh: [mục lục](docs/README.md), [ghi âm và cuộc gọi](docs/recording.md), [bản chép lời](docs/transcript.md), [từ khóa](docs/keywords.md), [biên bản](docs/minutes.md), [chia sẻ](docs/sharing.md), [kiến trúc](docs/architecture.md), [đóng góp](CONTRIBUTING.md), [lịch sử thay đổi](CHANGELOG.md).

## Tự build

Cần Command Line Tools hoặc Xcode:

```bash
scripts/build-app.sh --install   # build rồi chép Quorum.app vào ~/Applications
scripts/package.sh               # tạo dist/Quorum-<version>.dmg
scripts/test.sh
```

[App iPhone](docs/iphone.md) nằm cùng thư mục và dùng chung mã với app Mac. App cần Xcode và còn đang thử nghiệm: mở `ios/Quorum.xcodeproj`, hoặc cắm iPhone rồi chạy `scripts/ios.sh install <team>`.

## Ghi công và giấy phép

[MIT](LICENSE), trừ `Vendor/FluidAudio` (Apache 2.0) cùng các mô hình và đoạn âm thanh trong `Resources` (CC BY 4.0); mỗi phần có tệp giấy phép riêng.

Quorum dùng [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp), một phần [FluidAudio](https://github.com/FluidInference/FluidAudio), mô hình giọng nói WeSpeaker ở dạng Core ML của [FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml) (CC BY 4.0) và [Ollama](https://ollama.com).

Cuộc họp mẫu tiếng Anh trong `Tests/Demo` lấy từ cuộc họp ES2002a của [AMI Meeting Corpus](https://groups.inf.ed.ac.uk/ami/corpus/) (CC BY 4.0), đã rút gọn và chỉnh nhẹ. Cuộc họp mẫu tiếng Việt trích [một buổi họp kế hoạch SkyNext đăng trên YouTube](https://www.youtube.com/watch?v=vo6140uhZnU) (Creative Commons Attribution), đã đổi tên người. Biên bản của cả hai được viết riêng cho ảnh minh họa.
