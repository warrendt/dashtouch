"""Fresh process-level evidence, not proof of the focused field or prompt."""
import ctypes as c
from functools import cache


ALLOWED = frozenset({
    # Passwords hosts the locked-window prompt. Its authentication XPC
    # service is not the foreground application and is not a destination.
    "/System/Applications/Passwords.app/Contents/MacOS/Passwords",
    "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
    "/System/Library/CoreServices/AuthorizationPromptService.app/Contents/MacOS/AuthorizationPromptService",
    "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow",
    "/System/Library/CoreServices/ScreenSaverEngine.app/Contents/MacOS/ScreenSaverEngine",
    "/System/Library/Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle/Contents/MacOS/SecurityAgent",
})


class _ProcessSerialNumber(c.Structure):
    _fields_ = [("high", c.c_uint32), ("low", c.c_uint32)]


@cache
def _functions():
    # Cache bindings only, never evidence. Missing legacy symbols deny the match.
    root = "/System/Library/Frameworks/"
    hi = c.CDLL(root + "ApplicationServices.framework/Frameworks/HIServices.framework/HIServices")
    secure = c.CDLL(root + "Carbon.framework/Frameworks/HIToolbox.framework/HIToolbox").IsSecureEventInputEnabled
    path = c.CDLL("/usr/lib/libproc.dylib").proc_pidpath
    psn = c.POINTER(_ProcessSerialNumber)
    secure.argtypes, secure.restype = [], c.c_uint8
    hi.GetFrontProcess.argtypes, hi.GetFrontProcess.restype = [psn], c.c_int16
    hi.GetProcessPID.argtypes, hi.GetProcessPID.restype = [psn, c.POINTER(c.c_int)], c.c_int32
    path.argtypes, path.restype = [c.c_int, c.c_void_p, c.c_uint32], c.c_int
    return secure, hi.GetFrontProcess, hi.GetProcessPID, path


def native_probe():
    secure, front, process_pid, path = _functions()
    psn, pid = _ProcessSerialNumber(), c.c_int()
    if secure() != 1:
        return False, None, None
    if front(c.byref(psn)) or process_pid(c.byref(psn), c.byref(pid)) or pid.value <= 0:
        return None
    buf = c.create_string_buffer(4096)
    n = path(pid.value, buf, len(buf))
    if not 0 < n < len(buf) - 1 or n != len(buf.value):
        return None
    return secure() == 1, pid.value, buf.value.decode("utf-8")


def sample(probe, expected=None):
    """Require two consecutive complete reads and, if supplied, the original identity."""
    try:
        for _ in range(2):
            secure, pid, path = probe()
            if secure is False:
                return None, "secure_input_off"
            if secure is not True or type(pid) is not int or pid <= 0 or not path:
                return None, "unavailable"
            if path not in ALLOWED:
                return None, "unsupported_focus"
            if expected is not None and expected != (pid, path):
                return None, "stopped"
            expected = pid, path
        return expected, None
    except Exception:
        return None, "unavailable"
