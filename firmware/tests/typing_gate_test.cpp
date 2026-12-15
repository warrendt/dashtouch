#include <CommonCrypto/CommonHMAC.h>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>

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
  printf("1..%d\n", tests);
  return failures != 0;
}
