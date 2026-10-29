#include "flutter_window.h"

#include <cstring>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  StopMicCapture();
  StopPlayback();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetupAudioChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  StopMicCapture();
  StopPlayback();
  audio_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupAudioChannel() {
  audio_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "xmeye_local_pro/audio",
          &flutter::StandardMethodCodec::GetInstance());

  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "playPcm16") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto data_it = args->find(flutter::EncodableValue("data"));
            auto rate_it = args->find(flutter::EncodableValue("sampleRate"));
            int sample_rate = 8000;
            if (rate_it != args->end()) {
              if (const auto* r = std::get_if<int32_t>(&rate_it->second)) {
                sample_rate = *r;
              }
            }
            if (data_it != args->end()) {
              if (const auto* bytes =
                      std::get_if<std::vector<uint8_t>>(&data_it->second)) {
                if (!bytes->empty()) {
                  PlayPcm16(*bytes, sample_rate);
                }
              }
            }
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "stopPlayback") {
          StopPlayback();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "startMicCapture") {
          int sample_rate = 8000;
          int chunk_bytes = 640;
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto rate_it = args->find(flutter::EncodableValue("sampleRate"));
            if (rate_it != args->end()) {
              if (const auto* r = std::get_if<int32_t>(&rate_it->second)) {
                sample_rate = *r;
              }
            }
            auto chunk_it = args->find(flutter::EncodableValue("chunkBytes"));
            if (chunk_it != args->end()) {
              if (const auto* c = std::get_if<int32_t>(&chunk_it->second)) {
                chunk_bytes = *c;
              }
            }
          }
          bool ok = StartMicCapture(sample_rate, chunk_bytes);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "stopMicCapture") {
          StopMicCapture();
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::PlayPcm16(const std::vector<uint8_t>& data,
                              int sample_rate) {
  if (sample_rate < 4000 || sample_rate > 48000) {
    sample_rate = 8000;
  }

  if (wave_out_ != nullptr && current_play_sample_rate_ != sample_rate) {
    StopPlayback();
  }

  if (wave_out_ == nullptr) {
    WAVEFORMATEX wfx{};
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    wfx.nChannels = 1;
    wfx.nSamplesPerSec = static_cast<DWORD>(sample_rate);
    wfx.wBitsPerSample = 16;
    wfx.nBlockAlign = 2;
    wfx.nAvgBytesPerSec = static_cast<DWORD>(sample_rate * 2);
    wfx.cbSize = 0;

    MMRESULT res = waveOutOpen(&wave_out_, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL);
    if (res != MMSYSERR_NOERROR || wave_out_ == nullptr) {
      wave_out_ = nullptr;
      return;
    }
    current_play_sample_rate_ = sample_rate;
    next_out_buffer_ = 0;
  }

  WAVEHDR& hdr = out_headers_[next_out_buffer_];
  std::vector<uint8_t>& buf = out_buffers_[next_out_buffer_];
  next_out_buffer_ = (next_out_buffer_ + 1) % kNumOutBuffers;

  if (hdr.dwFlags & WHDR_PREPARED) {
    if (!(hdr.dwFlags & WHDR_DONE)) {
      // Buffer pool full, skip frame to prevent audio lag accumulation
      return;
    }
    waveOutUnprepareHeader(wave_out_, &hdr, sizeof(WAVEHDR));
  }

  buf = data;
  std::memset(&hdr, 0, sizeof(WAVEHDR));
  hdr.lpData = reinterpret_cast<LPSTR>(buf.data());
  hdr.dwBufferLength = static_cast<DWORD>(buf.size());

  if (waveOutPrepareHeader(wave_out_, &hdr, sizeof(WAVEHDR)) ==
      MMSYSERR_NOERROR) {
    waveOutWrite(wave_out_, &hdr, sizeof(WAVEHDR));
  }
}

void FlutterWindow::StopPlayback() {
  if (wave_out_ == nullptr) {
    return;
  }
  waveOutReset(wave_out_);
  for (size_t i = 0; i < kNumOutBuffers; ++i) {
    if (out_headers_[i].dwFlags & WHDR_PREPARED) {
      waveOutUnprepareHeader(wave_out_, &out_headers_[i], sizeof(WAVEHDR));
    }
    std::memset(&out_headers_[i], 0, sizeof(WAVEHDR));
    out_buffers_[i].clear();
  }
  waveOutClose(wave_out_);
  wave_out_ = nullptr;
  current_play_sample_rate_ = 0;
}

bool FlutterWindow::StartMicCapture(int sample_rate, int chunk_bytes) {
  StopMicCapture();
  if (sample_rate < 4000 || sample_rate > 48000) {
    sample_rate = 8000;
  }
  if (chunk_bytes < 160 || chunk_bytes > 4096) {
    chunk_bytes = 640;
  }

  WAVEFORMATEX wfx{};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = 1;
  wfx.nSamplesPerSec = static_cast<DWORD>(sample_rate);
  wfx.wBitsPerSample = 16;
  wfx.nBlockAlign = 2;
  wfx.nAvgBytesPerSec = static_cast<DWORD>(sample_rate * 2);
  wfx.cbSize = 0;

  MMRESULT res = waveInOpen(
      &wave_in_, WAVE_MAPPER, &wfx,
      reinterpret_cast<DWORD_PTR>(GetHandle()), 0, CALLBACK_WINDOW);
  if (res != MMSYSERR_NOERROR || wave_in_ == nullptr) {
    wave_in_ = nullptr;
    return false;
  }

  is_recording_mic_ = true;
  for (size_t i = 0; i < kNumInBuffers; ++i) {
    in_buffers_[i].assign(static_cast<size_t>(chunk_bytes), 0);
    std::memset(&in_headers_[i], 0, sizeof(WAVEHDR));
    in_headers_[i].lpData = reinterpret_cast<LPSTR>(in_buffers_[i].data());
    in_headers_[i].dwBufferLength = static_cast<DWORD>(chunk_bytes);
    if (waveInPrepareHeader(wave_in_, &in_headers_[i], sizeof(WAVEHDR)) ==
        MMSYSERR_NOERROR) {
      waveInAddBuffer(wave_in_, &in_headers_[i], sizeof(WAVEHDR));
    }
  }

  if (waveInStart(wave_in_) != MMSYSERR_NOERROR) {
    StopMicCapture();
    return false;
  }
  return true;
}

void FlutterWindow::StopMicCapture() {
  is_recording_mic_ = false;
  if (wave_in_ == nullptr) {
    return;
  }
  waveInStop(wave_in_);
  waveInReset(wave_in_);
  for (size_t i = 0; i < kNumInBuffers; ++i) {
    if (in_headers_[i].dwFlags & WHDR_PREPARED) {
      waveInUnprepareHeader(wave_in_, &in_headers_[i], sizeof(WAVEHDR));
    }
    std::memset(&in_headers_[i], 0, sizeof(WAVEHDR));
    in_buffers_[i].clear();
  }
  waveInClose(wave_in_);
  wave_in_ = nullptr;
}

void FlutterWindow::OnWaveInData(WAVEHDR* header) {
  if (!is_recording_mic_ || wave_in_ == nullptr || header == nullptr) {
    return;
  }
  if (header->dwBytesRecorded > 0 && audio_channel_ != nullptr) {
    const uint8_t* ptr = reinterpret_cast<const uint8_t*>(header->lpData);
    std::vector<uint8_t> chunk(ptr, ptr + header->dwBytesRecorded);
    audio_channel_->InvokeMethod(
        "onMicPcmChunk",
        std::make_unique<flutter::EncodableValue>(std::move(chunk)));
  }
  if (is_recording_mic_ && wave_in_ != nullptr) {
    header->dwBytesRecorded = 0;
    header->dwFlags &= ~WHDR_DONE;
    waveInAddBuffer(wave_in_, header, sizeof(WAVEHDR));
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Capture window state before Flutter processes or closes
  if (message == WM_CLOSE || message == WM_DESTROY || message == WM_EXITSIZEMOVE) {
    SaveWindowPlacement();
  }

  if (message == MM_WIM_DATA) {
    OnWaveInData(reinterpret_cast<WAVEHDR*>(lparam));
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
