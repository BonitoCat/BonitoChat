// Makes opening the camera faster.
//
// WebRTC asks the camera for every combination of 15 pixel formats and 13 sizes
// before it opens it. Each question is a request over USB, so this takes 2.5
// seconds on a common webcam and blocks the UI in the meantime. The answers are
// not used at all: WebRTC is told to use a fixed size afterwards.
//
// So these questions are answered right away here. Nothing else in WebRTC uses
// VIDIOC_TRY_FMT, and other libraries are not affected.

#include <dlfcn.h>
#include <errno.h>
#include <linux/videodev2.h>
#include <string.h>

#include <cstdarg>

static bool called_by_webrtc(const void* return_address) {
  Dl_info info;
  return dladdr(return_address, &info) != 0 && info.dli_fname != nullptr &&
         strstr(info.dli_fname, "libwebrtc") != nullptr;
}

extern "C" __attribute__((visibility("default"))) int ioctl(
    int fd, unsigned long request, ...) noexcept {
  typedef int (*Ioctl)(int, unsigned long, ...);
  static const Ioctl real_ioctl =
      reinterpret_cast<Ioctl>(dlsym(RTLD_NEXT, "ioctl"));

  va_list args;
  va_start(args, request);
  void* argument = va_arg(args, void*);
  va_end(args);

  if (request == VIDIOC_TRY_FMT &&
      called_by_webrtc(__builtin_return_address(0))) {
    errno = EINVAL;
    return -1;
  }

  return real_ioctl(fd, request, argument);
}
