#include <CommonCrypto/CommonHMAC.h>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>
#include "../dashtouch/typing_gate.h"
using typing::Result;
using std::string;

static const string known = "d7d6c8777bb09947ee056bd9d40d3ca37fee873f3199deba4b8beca92e177981";
static bool mac(const uint8_t* msg, size_t n, uint8_t* out) {
  uint8_t key[32];
  for (int i = 0; i < 32; ++i) key[i] = i;
  CCHmac(kCCHmacAlgSHA256, key, sizeof(key), msg, n, out);
  return true;
}

struct Fake {
  uint32_t clock = 0, wait = 0;
  int checks = 0, finished = 0, interrupt = 0;
  string input = "PW fake\n", text = "abc", output, reply, previous;
  uint8_t nonce[16];
  Fake() { for (int i = 0; i < 16; ++i) nonce[i] = i; }
  uint32_t now() { return clock; }
  int read() {
    if (wait || input.empty()) return -1;
    int c = uint8_t(input.front());
    input.erase(0, 1);
    return c;
  }
  void idle() { ++clock; if (wait) --wait; }
  size_t decrypt(const char* line, char* out, size_t n) {
    if (strcmp(line, "PW fake") || text.size() >= n) return 0;
    memcpy(out, text.data(), text.size());
    return text.size();
  }
  bool random(uint8_t* challenge) {
    for (int i = 0; i < 16; ++i) challenge[i] = 16 + i + checks;
    return true;
  }
  void request(const uint8_t* challenge) {
    ++checks;
    string msg = "DTCONT1";
    msg.append((char*)nonce, 16).append((const char*)challenge, 16);
    uint8_t tag[32];
    mac((const uint8_t*)msg.data(), msg.size(), tag);
    char encoded[65];
    typing::hex(tag, 32, encoded);
    string valid = string("CONTINUE ") + encoded + "\n";
    input += checks == interrupt ? reply : valid;
    previous = valid;
  }
  bool approved(const char* line, const uint8_t* challenge) {
    return typing::verify(line, nonce, challenge, mac);
  }
  bool write(uint8_t c) { output += c; return true; }
  void finish() { ++finished; typing::wipe(nonce); }
};

static int tests, failures;
static void check(bool ok, const char* name) {
  printf("%sok %d - %s\n", ok ? "" : "not ", ++tests, name);
  if (!ok) ++failures;
}

int main() {
  puts("TAP version 13");
  // Guard the integration too: the sketch must not bypass the tested gate.
  std::ifstream sketch("firmware/dashtouch/dashtouch.ino");
  std::string source(std::istreambuf_iterator<char>(sketch), {});
  check(source.find("Keyboard.print(") == std::string::npos &&
        source.find("typing::run(") != std::string::npos, "match routes output through gate");
  Fake odd;
  check(typing::run(odd, true) == Result::Complete && odd.output == "abc\n" &&
        odd.checks == 3 && odd.finished == 1, "odd chunks and separate Return");
  Fake even;
  even.text = "ab";
  check(typing::run(even, false) == Result::Complete && even.output == "ab" &&
        even.checks == 1 && even.previous == "CONTINUE " + known + "\n", "known HMAC and no Return");
  Fake lost;
  lost.interrupt = 1;
  check(typing::run(lost, true) == Result::Stopped && lost.output.empty() &&
        lost.finished == 1, "no approval no output");
  for (int c = 0; c <= 255; ++c) {
    Fake f;
    f.text += char(c);
    bool printable = c >= 32 && c <= 126;
    Result r = typing::run(f, true);
    if (printable ? r != Result::Complete || f.output != f.text + "\n" :
                    r != Result::Stopped || !f.output.empty() || f.checks) {
      check(false, "full byte range preflight");
      break;
    }
    if (c == 255) check(true, "full byte range preflight");
  }
  printf("1..%d\n", tests);
  return failures != 0;
}
