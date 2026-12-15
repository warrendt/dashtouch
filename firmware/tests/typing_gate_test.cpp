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
  uint32_t clock = 0, wait = 0, latency = 0;
  bool paused = false, stuck = false, rng = true, tail = false, wiped = true;
  bool stopAfterByte = false;
  const char* plaintext = nullptr;
  const uint8_t* lastChallenge = nullptr;
  int acks = 0;
  string after;
  void pause(bool on) { paused = on; ++acks; }
  bool blocked() { return paused || (!wait && !input.empty()); }
  void discard() { tail = true; }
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
    plaintext = out;
    if (strcmp(line, "PW fake") || text.size() >= n) return 0;
    memcpy(out, text.data(), text.size());
    return text.size();
  }
  bool random(uint8_t* challenge) {
    for (int i = 0; i < 16; ++i) challenge[i] = 16 + i + (stuck ? 0 : checks);
    return rng;
  }
  void request(const uint8_t* challenge) {
    lastChallenge = challenge;
    ++checks;
    wait = latency;
    string msg = "DTCONT1";
    msg.append((char*)nonce, 16).append((const char*)challenge, 16);
    uint8_t tag[32];
    mac((const uint8_t*)msg.data(), msg.size(), tag);
    char encoded[65];
    typing::hex(tag, 32, encoded);
    string valid = string("CONTINUE ") + encoded + "\n";
    input += checks == interrupt ? reply : valid;
    input += after;
    previous = valid;
  }
  bool approved(const char* line, const uint8_t* challenge) {
    return typing::verify(line, nonce, challenge, mac);
  }
  bool write(uint8_t c) {
    output += c;
    if (stopAfterByte) input += "STOP\n";
    return true;
  }
  void finish() {
    ++finished;
    if (plaintext) for (int i = 0; i < 128; ++i) wiped &= !plaintext[i];
    if (lastChallenge) for (int i = 0; i < 16; ++i) wiped &= !lastChallenge[i];
    plaintext = nullptr;
    lastChallenge = nullptr;
    typing::wipe(nonce);
  }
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
        odd.checks == 3 && odd.finished == 1 && odd.wiped, "odd chunks and separate Return");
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
  Fake pause;
  pause.input = "PAUSE 1\nPW fake\n";
  check(typing::run(pause, true) == Result::Stopped && pause.paused && pause.acks == 1 &&
        pause.finished == 1 && pause.output.empty(), "pause interrupts initial wait");
  Fake resume;
  resume.input = "PAUSE 0\r\nPW fake\n";
  check(typing::run(resume, false) == Result::Complete && resume.acks == 1 &&
        !resume.paused, "resume acknowledged during wait");
  for (int i = 1; i <= 3; ++i) {
    for (string reply : {"STOP\n", "PAUSE 1\n", "", "CONTINUE invalid\n"}) {
      Fake f;
      f.interrupt = i;
      f.reply = reply;
      string name = "interrupt step " + std::to_string(i) + " " +
                    (reply.empty() ? "timeout" : reply.substr(0, reply.find_first_of(" \n")));
      check(typing::run(f, true) == Result::Stopped && f.output == f.text.substr(0, 2*(i-1)) &&
            f.finished == 1 && f.wiped && f.paused == (reply == "PAUSE 1\n") && f.checks == i, name.c_str());
    }
  }
  Fake queued;
  queued.after = "PAUSE 1\n";
  check(typing::run(queued, true) == Result::Stopped && queued.output.empty(), "queued pause vetoes approval");
  Fake mid;
  mid.stopAfterByte = true;
  check(typing::run(mid, true) == Result::Stopped && mid.output == "a" && mid.wiped,
        "queued interruption between bytes");
  typing::Pause state;
  uint32_t start = UINT32_MAX - 30000;
  state.set(true, start);
  state.set(true, start + 60000);
  check(!state.expire(start + 149999) && state.active && state.expire(start + 150000) &&
        !state.active && !state.expire(start + 150001) && pause.output.empty(),
        "pause refresh across wrap expires once without replay");
  Fake fresh;
  typing::TouchLatch latch;
  bool once = latch.capture(0);
  for (int poll = 0; poll < 100; ++poll) once &= !latch.capture(0);
  check(once && !latch.capture(-1) && !latch.capture(0) && !latch.capture(3) &&
        !latch.capture(0), "held finger and read errors cannot restart a stopped match");
  check(!latch.capture(2) && latch.capture(0), "explicit lift rearms the next touch");
  fresh.text.assign(127, '~');
  check(typing::run(fresh, true) == Result::Complete && fresh.output == fresh.text + "\n" &&
        fresh.checks == 65 && fresh.wiped, "new match at maximum length");
  Fake late;
  late.input = even.previous;
  check(typing::run(late, true) != Result::Complete && !late.checks && late.output.empty(),
        "late tag cannot start a new event");
  for (unsigned delay : {499, 500}) {
    Fake f;
    f.clock = UINT32_MAX-200;
    f.latency = delay;
    check(typing::run(f, true) == (delay == 499 ? Result::Complete : Result::Stopped) &&
          f.output == (delay == 499 ? "abc\n" : ""), delay == 499 ? "499 ms wrap" : "500 ms wrap");
  }
  Fake partial;
  partial.interrupt = 1;
  partial.reply = "CONTINUE "+known;
  check(typing::run(partial, true) == Result::Stopped && partial.tail && partial.clock == 500 &&
        partial.output.empty(), "partial input fixed deadline and discard");
  Fake initial;
  initial.input.clear();
  check(typing::run(initial, true) == Result::Timeout && initial.clock == 3000 &&
        initial.finished == 1, "initial timeout");
  Fake bad;
  bad.input = "PW bad\n";
  check(typing::run(bad, true) == Result::BadResponse && !bad.checks, "initial bad response");
  Fake repeat;
  repeat.stuck = true;
  check(typing::run(repeat, true) == Result::Stopped && repeat.output == "ab", "repeated RNG output");
  Fake fail;
  fail.rng = false;
  check(typing::run(fail, true) == Result::Stopped && fail.output.empty(), "RNG failure");
  Fake replay;
  replay.interrupt = 2;
  replay.reply = even.previous;
  check(typing::run(replay, true) == Result::Stopped && replay.output == "ab", "wrong challenge replay");
  Fake stale;
  stale.nonce[0]++;
  stale.interrupt = 1;
  stale.reply = even.previous;
  check(typing::run(stale, true) == Result::Stopped && stale.output.empty(), "wrong event replay");
  for (string tag : {"D"+known.substr(1), known.substr(1), known+"0", known+string(1,0), string(500,'a')}) {
    Fake f;
    f.interrupt = 1;
    f.reply = "CONTINUE " + tag + "\n";
    check(typing::run(f, true) == Result::Stopped && f.output.empty() && f.finished == 1,
          ("invalid framing case " + std::to_string(tests)).c_str());
  }
  printf("1..%d\n", tests);
  return failures != 0;
}
