#ifndef FLUTTER_LINUX_VIDEO_PLAYER_H_
#define FLUTTER_LINUX_VIDEO_PLAYER_H_

#include <flutter_linux/flutter_linux.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct _LinuxVideoHost LinuxVideoHost;

LinuxVideoHost* linux_video_host_new(FlBinaryMessenger* messenger,
                                     FlTextureRegistrar* registrar);
void linux_video_host_free(LinuxVideoHost* host);

#ifdef __cplusplus
}
#endif

#endif  // FLUTTER_LINUX_VIDEO_PLAYER_H_
