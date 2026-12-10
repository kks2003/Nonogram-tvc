// TVC demó - natív ep128emu tesztmeghajtó (az Ep128web emulátormagjával)
//   harness <rom-csomag> <név> <másodperc>
// Környezet: MACHINE (tvc64-12 | tvc64p-22 | tvc32-12), SHOTS="mp,mp,..."
// (képernyőképek PPM-ben a SHOTDIR könyvtárba, név: shot_<mp>.ppm),
// WAV=fájl (hangfelvétel a betöltéstől), TRACE=1 (PC másodpercenként),
// DUMP=cím,hossz (hex, a végén).
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <sys/stat.h>
extern "C" {
const char *ep_last_error();
int ep_init(int);
int ep_set_machine_type(int);
int ep_reset_memory(int);
int ep_load_rom(int, const char *, int);
int ep_reset(int);
void ep_set_tvc_slot(int, int);
int ep_run(int);
int ep_pc();
int ep_read_memory(int);
void ep_set_key(int, int);
int ep_unpack_rom_package(const char *, const char *);
const float *ep_audio_buffer();
int ep_audio_frames();
void ep_audio_clear();
const uint32_t *ep_frame_buffer();
int ep_frame_width();
int ep_frame_height();
void ep_dbg_measure_start(int, int, int, int, int);
void ep_dbg_measure_stop();
int ep_dbg_measure_count();
int ep_dbg_measure_kept();
const double *ep_dbg_measure_samples();
}
static std::vector<int16_t> audio;
static bool recording = false;
static void step()
{
  ep_run(20000);
  if (recording) {
    const float *b = ep_audio_buffer();
    int n = ep_audio_frames();
    for (int i = 0; i < n; i++) {
      float v = b[i * 2] * 32767.0f;
      audio.push_back(int16_t(v > 32767 ? 32767 : (v < -32768 ? -32768 : v)));
    }
  }
  ep_audio_clear();
}
static void runMs(int ms) { for (int i = 0; i < ms / 20; i++) step(); }
static void key(int k) { ep_set_key(k, 1); runMs(100); ep_set_key(k, 0); runMs(100); }
static void typeText(const char *t)
{
  static const int lcodes[26] = {0x0E,0x02,0x03,0x0B,0x15,0x0C,0x0A,0x08,0x48,0x30,0x32,0x34,0x40,
                                 0x00,0x4A,0x4C,0x11,0x13,0x0D,0x14,0x10,0x04,0x16,0x05,0x06,0x12};
  static const int digits[10] = {0x4B,0x19,0x1E,0x1D,0x1B,0x1C,0x1A,0x18,0x28,0x2A};
  for (; *t; t++) {
    if (*t == '"') {
      ep_set_key(0x07, 1); runMs(60); ep_set_key(0x1E, 1); runMs(80); ep_set_key(0x1E, 0); runMs(40);
      ep_set_key(0x07, 0); runMs(60);
    } else if (*t >= 'a' && *t <= 'z') key(lcodes[*t - 'a']);
    else if (*t >= '0' && *t <= '9') key(digits[*t - '0']);
    else if (*t == ' ') key(0x46);
    else if (*t == '\n') key(0x3E);
  }
}
static void writeWav(const char *fn, int rate)
{
  FILE *f = std::fopen(fn, "wb");
  if (!f) return;
  uint32_t n = uint32_t(audio.size()) * 2;
  auto u32 = [&](uint32_t v) { std::fwrite(&v, 4, 1, f); };
  auto u16 = [&](uint16_t v) { std::fwrite(&v, 2, 1, f); };
  std::fwrite("RIFF", 1, 4, f); u32(36 + n); std::fwrite("WAVEfmt ", 1, 8, f);
  u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16);
  std::fwrite("data", 1, 4, f); u32(n);
  std::fwrite(audio.data(), 2, audio.size(), f);
  std::fclose(f);
}
static void shot(const std::string &fn)
{
  int w = ep_frame_width(), h = ep_frame_height();
  const uint32_t *fb = ep_frame_buffer();
  if (FILE *f = std::fopen(fn.c_str(), "wb")) {
    std::fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; i++) {
      uint32_t px = fb[i];
      std::fputc(px & 255, f); std::fputc((px >> 8) & 255, f); std::fputc((px >> 16) & 255, f);
    }
    std::fclose(f);
  }
}
int main(int argc, char **argv)
{
  if (argc < 4) { std::fprintf(stderr, "usage: %s pkg name seconds\n", argv[0]); return 2; }
  mkdir("/tmp/tvcroms", 0755);
  if (ep_init(48000) != 0 || ep_set_machine_type(1) != 0) { std::fprintf(stderr, "init %s\n", ep_last_error()); return 1; }
  if (ep_unpack_rom_package(argv[1], "/tmp/tvcroms") < 10) { std::fprintf(stderr, "unpack %s\n", ep_last_error()); return 1; }
  std::string machine = std::getenv("MACHINE") ? std::getenv("MACHINE") : "tvc64-12";
  bool b12 = machine.find("-12") != std::string::npos;
  ep_reset_memory(machine == "tvc32-12" ? 48 : (machine == "tvc64-12" ? 80 : 128));
  const struct { int seg; const char *f; } roms[] = {{0, b12 ? "tvc12_sys.rom" : "tvc22_sys.rom"},
                                                     {2, b12 ? "tvc12_ext.rom" : "tvc22_ext.rom"},
                                                     {4, "tvcfileio.rom"}};
  for (auto &r : roms) {
    std::string p = std::string("/tmp/tvcroms/") + r.f;
    if (ep_load_rom(r.seg, p.c_str(), 0) != 0) { std::fprintf(stderr, "rom %s: %s\n", r.f, ep_last_error()); return 1; }
  }
  ep_reset(1);
  runMs(4000);
  key(0x3E); runMs(3000);
  std::string cmd = std::string(" load \"") + argv[2] + "\"\n";
  recording = true;
  typeText(cmd.c_str());
  double secs = std::atof(argv[3]);
  std::vector<double> shots;
  if (const char *s = std::getenv("SHOTS")) {
    std::string all(s);
    size_t p = 0;
    while (p < all.size()) {
      shots.push_back(std::atof(all.c_str() + p));
      size_t q = all.find(',', p);
      if (q == std::string::npos) break;
      p = q + 1;
    }
  }
  std::string dir = std::getenv("SHOTDIR") ? std::getenv("SHOTDIR") : ".";
  bool trace = std::getenv("TRACE") != 0;
  // VIDEO=fájl.mp4: minden második képkocka (25 fps) az ffmpeg-nek, a demó
  // indulásától; a hangot a WAV-ból utólag keverjük hozzá
  FILE *vid = 0;
  long vframes = 0;
  long fr = 0, total = long(secs * 50);
  // MEASURE=start,stop (hex): ciklusmérés a két cím között
  int mStart = -1, mStop = -1;
  if (const char *m = std::getenv("MEASURE")) {
    std::sscanf(m, "%x,%x", (unsigned *) &mStart, (unsigned *) &mStop);
    ep_dbg_measure_start(mStart, -1, mStop, -1, 0);
  }
  size_t si = 0;
  for (; fr < total; fr++) {
    // PRESS="mp:kód,mp:kód" - billentyű 0,2 mp-re (a betöltés utáni időben)
    if (const char *pr = std::getenv("PRESS")) {
      double t0 = fr / 50.0;
      const char *p = pr;
      while (*p) {
        double t; int k;
        if (std::sscanf(p, "%lf:%x", &t, &k) == 2) {
          if (t0 >= t && t0 < t + 0.2) ep_set_key(k, 1);
          if (t0 >= t + 0.2 && t0 < t + 0.24) ep_set_key(k, 0);
        }
        const char *q = std::strchr(p, ',');
        if (!q) break;
        p = q + 1;
      }
    }
    step();
    double now = fr / 50.0;
    // a demó saját ideje: a mag fut (0038h: JP), a V_FRAME (0F00h) számlál
    static bool seen = false;
    if (std::getenv("DEMOTIME")) {
      if (ep_read_memory(0x38) == 0xC3) seen = true;
      else if (seen && std::getenv("CRASHDUMP")) {
        std::printf("CRASH pc=%04x\n", ep_pc());
        for (int a = 0; a < 0x100; a++) std::printf("%02x%s", ep_read_memory(a), (a & 31) == 31 ? "\n" : " ");
        return 3;
      }
      if (ep_read_memory(0x38) != 0xC3) now = -1;
      else now = (ep_read_memory(0x0F00) | (ep_read_memory(0x0F01) << 8)) / 50.0;
    }
    if (trace && (fr % 50 == 0 || (std::getenv("TRACEFROM") && now >= std::atof(std::getenv("TRACEFROM")) - 0.0)))
      std::printf("t=%.2f pc=%04x m38=%02x sp?\n", now, ep_pc(), ep_read_memory(0x38));
    if (std::getenv("VIDEO") && now >= 0 && (fr & 1) == 0) {
      int w = ep_frame_width(), h = ep_frame_height();
      if (!vid) {
        char cmd[512];
        std::snprintf(cmd, sizeof cmd, "ffmpeg -loglevel error -y -f rawvideo -pix_fmt rgb24 -s %dx%d -r 25 -i - "
                      "-vf scale=%d:%d:flags=neighbor -c:v libx264 -pix_fmt yuv420p -crf 20 '%s'",
                      w, h, w, h * 2, std::getenv("VIDEO"));
        vid = popen(cmd, "w");
        std::printf("video_start_sample=%zu\n", audio.size());
      }
      const uint32_t *fb = ep_frame_buffer();
      std::vector<uint8_t> row(size_t(w) * 3);
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          uint32_t px = fb[y * w + x];
          row[x * 3] = px & 255; row[x * 3 + 1] = (px >> 8) & 255; row[x * 3 + 2] = (px >> 16) & 255;
        }
        std::fwrite(row.data(), 1, row.size(), vid);
      }
      vframes++;
    }
    if (std::getenv("STOPAT") && now >= std::atof(std::getenv("STOPAT"))) break;
    while (si < shots.size() && now >= shots[si] && now >= 0) {
      char b[64]; std::snprintf(b, sizeof b, "/shot_%06.2f.ppm", shots[si]);
      shot(dir + b);
      si++;
    }
  }
  if (vid) pclose(vid);
  if (mStart >= 0) {
    int n = ep_dbg_measure_kept();
    const double *sm = ep_dbg_measure_samples();
    double sum = 0, mn = 1e18, mx = 0;
    for (int i = 0; i < n; i++) { double c = sm[i * 2 + 1]; sum += c; mn = c < mn ? c : mn; mx = c > mx ? c : mx;
      if (std::getenv("MEASURE_ALL") && i < 40) std::printf("  #%d %.0f\n", i, c); }
    std::printf("measure %04x-%04x: count=%d avg=%.0f min=%.0f max=%.0f\n", mStart, mStop,
                ep_dbg_measure_count(), n ? sum / n : 0, n ? mn : 0, mx);
    ep_dbg_measure_stop();
  }
  if (const char *w = std::getenv("WAV")) writeWav(w, 48000);
  if (const char *d = std::getenv("DUMP")) {
    unsigned a = 0, n = 0;
    std::sscanf(d, "%x,%x", &a, &n);
    std::printf("dump %04x:", a);
    for (unsigned i = 0; i < n; i++) std::printf(" %02x", ep_read_memory(int(a + i)));
    std::printf("\n");
  }
  std::printf("pc=%04x\n", ep_pc());
  return 0;
}
