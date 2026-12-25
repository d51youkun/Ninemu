/* SPDX-License-Identifier: GPL-3.0-or-later */
/* libretroコアのヘッドレス検証ハーネス（CI用）。
 * dlopenでコアを読み、自作テストROMを数百フレーム実行して
 * 映像・音声・ステートサイズを検証する。libretro.hには依存せず
 * 必要な型・定数だけをここに定義する（APIは安定した公開仕様）。
 *
 * 使い方: libretro_harness <core.dylib|.so> <rom.gb>
 */
#include <dlfcn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef bool (*retro_environment_t)(unsigned cmd, void *data);
typedef void (*retro_video_refresh_t)(const void *data, unsigned width,
                                      unsigned height, size_t pitch);
typedef void (*retro_audio_sample_t)(int16_t left, int16_t right);
typedef size_t (*retro_audio_sample_batch_t)(const int16_t *data, size_t frames);
typedef void (*retro_input_poll_t)(void);
typedef int16_t (*retro_input_state_t)(unsigned port, unsigned device,
                                       unsigned index, unsigned id);

struct retro_game_info {
    const char *path;
    const void *data;
    size_t size;
    const char *meta;
};
struct retro_system_info {
    const char *library_name;
    const char *library_version;
    const char *valid_extensions;
    bool need_fullpath;
    bool block_extract;
};
struct retro_game_geometry {
    unsigned base_width, base_height, max_width, max_height;
    float aspect_ratio;
};
struct retro_system_timing { double fps; double sample_rate; };
struct retro_system_av_info {
    struct retro_game_geometry geometry;
    struct retro_system_timing timing;
};
struct retro_variable { const char *key; const char *value; };

#define ENV_GET_CAN_DUPE 3
#define ENV_GET_SYSTEM_DIRECTORY 9
#define ENV_SET_PIXEL_FORMAT 10
#define ENV_GET_VARIABLE 15
#define ENV_GET_VARIABLE_UPDATE 17
#define ENV_GET_SAVE_DIRECTORY 31
#define ENV_GET_LANGUAGE 39
#define ENV_GET_INPUT_BITMASKS 52
#define ENV_GET_CORE_OPTIONS_VERSION 53
#define ENV_GET_MESSAGE_INTERFACE_VERSION 60

static unsigned g_frames = 0;
static unsigned g_width = 0, g_height = 0;
static uint32_t g_pixel_sum = 0;
static int g_nonzero_pixels = 0;
static long g_audio_frames = 0;
static int g_pixel_format = -1;
static const char *g_tmpdir = "/tmp";

static bool env_cb(unsigned cmd, void *data) {
    switch (cmd) {
    case ENV_SET_PIXEL_FORMAT:
        g_pixel_format = *(const int *)data;
        return true;
    case ENV_GET_SYSTEM_DIRECTORY:
    case ENV_GET_SAVE_DIRECTORY:
        *(const char **)data = g_tmpdir;
        return true;
    case ENV_GET_CAN_DUPE:
        *(bool *)data = true;
        return true;
    case ENV_GET_VARIABLE: {
        struct retro_variable *var = (struct retro_variable *)data;
        var->value = NULL; /* 既定値を使う */
        return false;
    }
    case ENV_GET_VARIABLE_UPDATE:
        *(bool *)data = false;
        return true;
    case ENV_GET_LANGUAGE:
        *(unsigned *)data = 0; /* RETRO_LANGUAGE_ENGLISH */
        return true;
    case ENV_GET_CORE_OPTIONS_VERSION:
        *(unsigned *)data = 0; /* 旧形式（SET_VARIABLES）でよい */
        return true;
    case ENV_GET_MESSAGE_INTERFACE_VERSION:
        *(unsigned *)data = 0;
        return true;
    case ENV_GET_INPUT_BITMASKS:
        return false;
    default:
        return false;
    }
}

static void video_cb(const void *data, unsigned width, unsigned height,
                     size_t pitch) {
    if (!data) return;
    g_frames++;
    g_width = width;
    g_height = height;
    const uint8_t *rows = (const uint8_t *)data;
    for (unsigned y = 0; y < height; y++) {
        const uint16_t *row = (const uint16_t *)(rows + y * pitch);
        for (unsigned x = 0; x < width; x++) {
            g_pixel_sum += row[x];
            if (row[x] != 0) g_nonzero_pixels++;
        }
    }
}

static void audio_cb(int16_t l, int16_t r) { (void)l; (void)r; g_audio_frames++; }
static size_t audio_batch_cb(const int16_t *data, size_t frames) {
    (void)data;
    g_audio_frames += (long)frames;
    return frames;
}
static void input_poll_cb(void) {}
static int16_t input_state_cb(unsigned port, unsigned device,
                              unsigned index, unsigned id) {
    (void)port; (void)device; (void)index; (void)id;
    return 0;
}


typedef void (*fn_set_environment)(retro_environment_t);
typedef void (*fn_set_video_refresh)(retro_video_refresh_t);
typedef void (*fn_set_audio_sample)(retro_audio_sample_t);
typedef void (*fn_set_audio_sample_batch)(retro_audio_sample_batch_t);
typedef void (*fn_set_input_poll)(retro_input_poll_t);
typedef void (*fn_set_input_state)(retro_input_state_t);
typedef void (*fn_void)(void);
typedef void (*fn_get_system_info)(struct retro_system_info *);
typedef void (*fn_get_system_av_info)(struct retro_system_av_info *);
typedef bool (*fn_load_game)(const struct retro_game_info *);
typedef size_t (*fn_size_void)(void);
typedef size_t (*fn_size_unsigned)(unsigned);
typedef unsigned (*fn_unsigned_void)(void);

#define SYM(handle, name, type)                                                \
    type name = (type)dlsym(handle, #name);                                    \
    if (!name) {                                                               \
        fprintf(stderr, "missing symbol: %s\n", #name);                        \
        return 1;                                                              \
    }

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: %s <core> <rom>\n", argv[0]);
        return 2;
    }
    const char *tmp = getenv("TMPDIR");
    if (tmp && *tmp) g_tmpdir = tmp;

    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        fprintf(stderr, "dlopen failed: %s\n", dlerror());
        return 1;
    }
    SYM(handle, retro_set_environment, fn_set_environment);
    SYM(handle, retro_set_video_refresh, fn_set_video_refresh);
    SYM(handle, retro_set_audio_sample, fn_set_audio_sample);
    SYM(handle, retro_set_audio_sample_batch,
        fn_set_audio_sample_batch);
    SYM(handle, retro_set_input_poll, fn_set_input_poll);
    SYM(handle, retro_set_input_state, fn_set_input_state);
    SYM(handle, retro_init, fn_void);
    SYM(handle, retro_deinit, fn_void);
    SYM(handle, retro_get_system_info, fn_get_system_info);
    SYM(handle, retro_get_system_av_info,
        fn_get_system_av_info);
    SYM(handle, retro_load_game, fn_load_game);
    SYM(handle, retro_unload_game, fn_void);
    SYM(handle, retro_run, fn_void);
    SYM(handle, retro_serialize_size, fn_size_void);
    SYM(handle, retro_get_memory_size, fn_size_unsigned);
    SYM(handle, retro_api_version, fn_unsigned_void);

    printf("retro_api_version: %u\n", retro_api_version());
    retro_set_environment(env_cb);
    struct retro_system_info sysinfo;
    memset(&sysinfo, 0, sizeof(sysinfo));
    retro_get_system_info(&sysinfo);
    printf("core: %s %s (ext: %s, need_fullpath: %d)\n",
           sysinfo.library_name, sysinfo.library_version,
           sysinfo.valid_extensions, sysinfo.need_fullpath);

    retro_set_video_refresh(video_cb);
    retro_set_audio_sample(audio_cb);
    retro_set_audio_sample_batch(audio_batch_cb);
    retro_set_input_poll(input_poll_cb);
    retro_set_input_state(input_state_cb);
    retro_init();

    FILE *f = fopen(argv[2], "rb");
    if (!f) { perror("rom"); return 1; }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *rom = malloc(size);
    if (fread(rom, 1, size, f) != (size_t)size) { perror("read"); return 1; }
    fclose(f);

    struct retro_game_info info = { argv[2], rom, (size_t)size, NULL };
    if (!retro_load_game(&info)) {
        fprintf(stderr, "retro_load_game failed\n");
        return 1;
    }
    struct retro_system_av_info av;
    memset(&av, 0, sizeof(av));
    retro_get_system_av_info(&av);
    printf("av: %ux%u fps=%.4f sample_rate=%.1f pixel_format=%d\n",
           av.geometry.base_width, av.geometry.base_height,
           av.timing.fps, av.timing.sample_rate, g_pixel_format);
    printf("serialize_size: %zu, save_ram_size: %zu\n",
           retro_serialize_size(), retro_get_memory_size(0));

    for (int i = 0; i < 300; i++) retro_run();

    printf("frames: %u (%ux%u) nonzero_pixels: %d pixel_sum: %u "
           "audio_frames: %ld\n",
           g_frames, g_width, g_height, g_nonzero_pixels, g_pixel_sum,
           g_audio_frames);

    int ok = 1;
    if (g_frames < 250) { fprintf(stderr, "FAIL: too few frames\n"); ok = 0; }
    if (g_width != 160 || g_height != 144) {
        fprintf(stderr, "FAIL: unexpected resolution\n"); ok = 0;
    }
    if (g_nonzero_pixels == 0) {
        fprintf(stderr, "FAIL: blank screen\n"); ok = 0;
    }
    if (g_audio_frames == 0) { fprintf(stderr, "FAIL: no audio\n"); ok = 0; }
    if (retro_serialize_size() == 0) {
        fprintf(stderr, "FAIL: serialize_size 0\n"); ok = 0;
    }

    retro_unload_game();
    retro_deinit();
    free(rom);
    printf(ok ? "HARNESS OK\n" : "HARNESS FAIL\n");
    return ok ? 0 : 1;
}
