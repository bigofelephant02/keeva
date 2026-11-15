"""Start and close the Windows Release runner on a private, non-input desktop."""
import ctypes as ct
from ctypes import wintypes as win
from pathlib import Path
import sys
import time
import uuid


class StartupInfo(ct.Structure):
    _fields_ = [
        ("size", win.DWORD),
        ("reserved", win.LPWSTR),
        ("desktop", win.LPWSTR),
        ("title", win.LPWSTR),
        ("options", win.DWORD * 8),
        ("show_window", win.WORD),
        ("reserved_size", win.WORD),
        ("reserved_data", win.LPVOID),
        ("standard_handles", win.HANDLE * 3),
    ]


class ProcessInformation(ct.Structure):
    _fields_ = [
        ("process", win.HANDLE),
        ("thread", win.HANDLE),
        ("pid", win.DWORD),
        ("thread_id", win.DWORD),
    ]


def verify(executable: Path) -> None:
    user = ct.WinDLL("user32", use_last_error=True)
    kernel = ct.WinDLL("kernel32", use_last_error=True)

    def bind(dll, name, result, *args):
        function = getattr(dll, name)
        function.restype = result
        function.argtypes = args
        return function

    enum_callback = ct.WINFUNCTYPE(win.BOOL, win.HWND, win.LPARAM)
    create_desktop = bind(
        user, "CreateDesktopW", win.HANDLE,
        win.LPCWSTR, win.LPCWSTR, win.LPVOID, win.DWORD, win.DWORD, win.LPVOID,
    )
    close_desktop = bind(user, "CloseDesktop", win.BOOL, win.HANDLE)
    enum_windows = bind(user, "EnumDesktopWindows", win.BOOL, win.HANDLE, enum_callback, win.LPARAM)
    window_owner = bind(user, "GetWindowThreadProcessId", win.DWORD, win.HWND, ct.POINTER(win.DWORD))
    class_name = bind(user, "GetClassNameW", ct.c_int, win.HWND, win.LPWSTR, ct.c_int)
    is_visible = bind(user, "IsWindowVisible", win.BOOL, win.HWND)
    client_rect = bind(user, "GetClientRect", win.BOOL, win.HWND, ct.POINTER(win.RECT))
    post_message = bind(user, "PostMessageW", win.BOOL, win.HWND, win.UINT, win.WPARAM, win.LPARAM)
    create_process = bind(
        kernel, "CreateProcessW", win.BOOL,
        win.LPCWSTR, win.LPWSTR, win.LPVOID, win.LPVOID, win.BOOL, win.DWORD,
        win.LPVOID, win.LPCWSTR, ct.POINTER(StartupInfo), ct.POINTER(ProcessInformation),
    )
    wait = bind(kernel, "WaitForSingleObject", win.DWORD, win.HANDLE, win.DWORD)
    exit_code = bind(kernel, "GetExitCodeProcess", win.BOOL, win.HANDLE, ct.POINTER(win.DWORD))
    terminate = bind(kernel, "TerminateProcess", win.BOOL, win.HANDLE, win.UINT)
    close_handle = bind(kernel, "CloseHandle", win.BOOL, win.HANDLE)

    desktop_name = "KeeluneVerification_" + uuid.uuid4().hex
    desktop = create_desktop(desktop_name, None, None, 0, 0x1FF, None)
    if not desktop:
        raise ct.WinError(ct.get_last_error())
    startup = StartupInfo(size=ct.sizeof(StartupInfo), desktop=f"WinSta0\\{desktop_name}")
    process = ProcessInformation()
    try:
        if not create_process(
            str(executable), None, None, None, False, 0, None,
            str(executable.parent), ct.byref(startup), ct.byref(process),
        ):
            raise ct.WinError(ct.get_last_error())
        windows = []

        @enum_callback
        def find_window(handle, _):
            owner = win.DWORD()
            window_owner(handle, ct.byref(owner))
            if owner.value == process.pid:
                label = ct.create_unicode_buffer(128)
                class_name(handle, label, len(label))
                if label.value == "FLUTTER_RUNNER_WIN32_WINDOW" and is_visible(handle):
                    windows.append(handle)
            return True

        deadline = time.monotonic() + 10
        while not windows and time.monotonic() < deadline and wait(process.process, 0) != 0:
            enum_windows(desktop, find_window, 0)
            if not windows:
                time.sleep(0.1)
        if not windows:
            raise RuntimeError("Keelune did not show its window on the private desktop")
        bounds = win.RECT()
        if not client_rect(windows[0], ct.byref(bounds)) or bounds.right <= 0 or bounds.bottom <= 0:
            raise RuntimeError("Keelune created an invalid client area")
        if not post_message(windows[0], 0x0010, 0, 0) or wait(process.process, 10_000) != 0:
            raise RuntimeError("Keelune did not close normally")
        code = win.DWORD()
        if not exit_code(process.process, ct.byref(code)) or code.value:
            raise RuntimeError(f"Keelune returned an unsuccessful exit code: {code.value}")
        print(f"Windows Release started and closed on a private desktop ({bounds.right} x {bounds.bottom})")
    finally:
        if process.process:
            if wait(process.process, 0) != 0:
                terminate(process.process, 1)
                wait(process.process, 10_000)
            close_handle(process.thread)
            close_handle(process.process)
        close_desktop(desktop)


if __name__ == "__main__":
    if sys.platform != "win32":
        sys.exit("Windows is required")
    root = Path(__file__).resolve().parent.parent
    executable = root / "apps/desktop/build/windows/x64/runner/Release/Keelune.exe"
    verify(executable.resolve(strict=True))
