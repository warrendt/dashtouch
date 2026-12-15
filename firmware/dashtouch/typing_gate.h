#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>

namespace typing {
template<class T> void wipe(T& value) {
  volatile uint8_t* p = reinterpret_cast<volatile uint8_t*>(&value);
  for (size_t i = 0; i < sizeof(value); ++i) p[i] = 0;
}

template<size_t N> struct Bytes {
  uint8_t data[N]{};
  ~Bytes() { wipe(data); }
};

inline void hex(const uint8_t* in, size_t n, char* out) {
  const char* digits = "0123456789abcdef";
  for (size_t i = 0; i < n; ++i) {
    *out++ = digits[in[i] >> 4];
    *out++ = digits[in[i] & 15];
  }
  *out = 0;
}

template<class Mac>
bool verify(const char* line, const uint8_t* nonce, const uint8_t* challenge, Mac mac) {
  if (strlen(line) != 73 || memcmp(line, "CONTINUE ", 9)) return false;
  Bytes<39> msg;
  memcpy(msg.data, "DTCONT1", 7);
  memcpy(msg.data + 7, nonce, 16);
  memcpy(msg.data + 23, challenge, 16);
  Bytes<32> tag;
  if (!mac(msg.data, sizeof(msg.data), tag.data)) return false;
  char expected[65];
  hex(tag.data, 32, expected);
  volatile uint8_t diff = 0;
  for (size_t i = 0; i < 64; ++i) diff = diff | (expected[i] ^ line[9+i]);
  wipe(expected);
  return diff == 0;
}

enum class Result { Complete, Timeout, BadResponse, Stopped };
enum class Read { Line, Timeout, Invalid };

// The R503's GenImg confirmation 0x02 is an explicit lift. A delayed
// response or sensor error isn't a lift, even after an interrupted match.
struct TouchLatch {
  bool waiting = false;
  bool capture(int result) {
    if (result == 0x02) waiting = false;
    if (result != 0 || waiting) return false;
    waiting = true;
    return true;
  }
};

struct Pause {
  bool active = false;
  uint32_t refreshed = 0;
  void set(bool on, uint32_t now) { active = on; refreshed = now; }
  bool expire(uint32_t now) {
    if (!active || uint32_t(now - refreshed) < 90000) return false;
    active = false;
    return true;
  }
};

template<class IO, size_t N>
Read receive(IO& io, char (&line)[N], uint32_t start, uint32_t limit) {
  size_t used = 0;
  while (uint32_t(io.now() - start) < limit) {
    int c = io.read();
    if (c < 0) { io.idle(); continue; }
    if (c == '\n') {
      if (used && line[used-1] == '\r') --used;
      line[used] = 0;
      if (!strcmp(line, "PAUSE 1")) {
        io.pause(true);
        return Read::Invalid;
      }
      if (!strcmp(line, "PAUSE 0")) {
        io.pause(false);
        used = 0;
        continue; // never reset the deadline
      }
      return uint32_t(io.now() - start) < limit ? Read::Line : Read::Timeout;
    }
    if (used == N-1 || (c != '\r' && (c < 32 || c > 126)) ||
        (used && line[used-1] == '\r')) {
      io.discard();
      return Read::Invalid;
    }
    line[used++] = char(c);
  }
  if (used) io.discard();
  return Read::Timeout;
}

// Only called for a locally matched, pending EV. Nothing can resume this frame.
template<class IO> Result run(IO& io, bool enter) {
  struct Session {
    IO& io;
    char line[414]{};  // PW prefix, nonce, separator, up to 192 hex-encoded bytes, CR, NUL
    char text[128]{};
    uint8_t challenges[65][16]{}; // 64 chunks plus optional Return
    ~Session() { wipe(line); wipe(text); wipe(challenges); io.finish(); }
  } s{io};
  Read reply = receive(io, s.line, io.now(), 3000);
  if (reply == Read::Timeout) return Result::Timeout;
  if (reply != Read::Line || !strcmp(s.line, "STOP")) return Result::Stopped;
  size_t len = io.decrypt(s.line, s.text, sizeof(s.text));
  wipe(s.line);
  if (!len || len >= sizeof(s.text)) return Result::BadResponse;
  // Check the authenticated length, not strlen: HID treats high bytes as keys.
  for (size_t i = 0; i < len; ++i)
    if (uint8_t(s.text[i]) < 32 || uint8_t(s.text[i]) > 126) return Result::Stopped;

  size_t step = 0;
  for (size_t pos = 0; pos < len || enter; pos += 2) {
    auto& challenge = s.challenges[step];
    if (!io.random(challenge)) return Result::Stopped;
    const uint8_t zero[16]{};
    if (!memcmp(challenge, zero, 16)) return Result::Stopped;
    for (size_t i = 0; i < step; ++i)
      if (!memcmp(challenge, s.challenges[i], 16)) return Result::Stopped;
    ++step;
    uint32_t start = io.now();
    io.request(challenge);
    if (receive(io, s.line, start, 500) != Read::Line ||
        !io.approved(s.line, challenge) || uint32_t(io.now()-start) >= 500)
      return Result::Stopped;
    wipe(s.line);
    // Any queued input (even a partial STOP/PAUSE) vetoes the write. The
    // command poller handles it after teardown; it cannot resume this event.
    auto allowed = [&]() { return !io.blocked() && uint32_t(io.now()-start) < 500; };
    if (pos >= len) return allowed() && io.write('\n') ? Result::Complete : Result::Stopped;
    for (size_t i = pos; i < len && i < pos+2; ++i)
      if (!allowed() || !io.write(s.text[i])) return Result::Stopped;
  }
  return Result::Complete;
}
} // namespace typing
