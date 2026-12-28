import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif os(Windows)
import WinSDK
#endif

/// Process facts read from the kernel, so polls don't start `ps` or `pgrep` every few seconds.
enum Processes {
    /// Whether the process exists, including one that belongs to another user.
    static func isAlive(_ pid: Int32) -> Bool {
        #if os(Windows)
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else {
            return GetLastError() == DWORD(ERROR_ACCESS_DENIED)
        }
        defer { CloseHandle(process) }
        // An exited process can still be opened while something holds a handle to it. 259 is STILL_ACTIVE.
        var code: DWORD = 0
        return GetExitCodeProcess(process, &code) && code == 259
        #else
        kill(pid, 0) == 0 || errno == EPERM
        #endif
    }
}

#if os(macOS)
extension Processes {
    /// The kernel's record of one process, or nil if it has exited.
    private static func info(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func parent(of pid: Int32) -> Int32? {
        info(pid).map { $0.kp_eproc.e_ppid }
    }

    /// The controlling terminal, e.g. /dev/ttys002.
    static func tty(of pid: Int32) -> String? {
        guard let dev = info(pid)?.kp_eproc.e_tdev, dev != -1, let name = devname(dev, S_IFCHR) else { return nil }
        let tty = String(cString: name)
        return tty.isEmpty || tty == "??" ? nil : "/dev/" + tty
    }

    /// The executable's path; nil for processes of other users.
    static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Whether a process whose name contains `fragment` runs, ignoring case, like `pgrep -i`.
    static func anyNamed(containing fragment: String) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return false }
        // Room for processes started between the two calls.
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &procs, &size, nil, 0) == 0 else { return false }
        let needle = fragment.lowercased()
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride).contains { proc in
            var comm = proc.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return name.lowercased().contains(needle)
        }
    }
}
#elseif os(Linux)
extension Processes {
    /// The fields of /proc/<pid>/stat from the state on. The name before them is in parentheses and
    /// can itself hold spaces and parentheses, so they start after the last ")".
    static func statFields(_ stat: String) -> [Substring]? {
        guard let nameEnd = stat.lastIndex(of: ")") else { return nil }
        return stat[stat.index(after: nameEnd)...].split(whereSeparator: \.isWhitespace)
    }

    private static func fields(of pid: Int32) -> [Substring]? {
        (try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8)).flatMap(statFields)
    }

    static func parent(of pid: Int32) -> Int32? {
        guard let fields = fields(of: pid), fields.count > 1 else { return nil }
        return Int32(fields[1])
    }

    /// The controlling terminal, e.g. /dev/pts/2.
    static func tty(of pid: Int32) -> String? {
        guard let fields = fields(of: pid), fields.count > 4, let device = Int32(fields[4]) else { return nil }
        return ttyName(device: UInt32(bitPattern: device))
    }

    /// The minor number is split around the major one: bits 0–7 and 20–31.
    static func ttyName(device: UInt32) -> String? {
        let major = (device >> 8) & 0xfff
        let minor = (device & 0xff) | ((device >> 12) & 0xfff00)
        switch major {
        case 136...143: return "/dev/pts/\((major - 136) << 20 | minor)"
        case 4 where minor < 64: return "/dev/tty\(minor)"
        default: return nil
        }
    }

    /// The executable's path; nil for processes of other users.
    static func path(of pid: Int32) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe")
    }

    /// Whether a process whose name contains `fragment` runs, ignoring case, like `pgrep -i`.
    static func anyNamed(containing fragment: String) -> Bool {
        let needle = fragment.lowercased()
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        return entries.contains { entry in
            guard Int32(entry) != nil,
                  let name = try? String(contentsOfFile: "/proc/\(entry)/comm", encoding: .utf8) else { return false }
            return name.lowercased().contains(needle)
        }
    }
}
#elseif os(Windows)
extension Processes {
    /// The first process in the system's list that `matches`.
    private static func first(where matches: (PROCESSENTRY32W) -> Bool) -> PROCESSENTRY32W? {
        guard let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0), snapshot != INVALID_HANDLE_VALUE
        else { return nil }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var more = Process32FirstW(snapshot, &entry)
        while more {
            if matches(entry) { return entry }
            more = Process32NextW(snapshot, &entry)
        }
        return nil
    }

    static func parent(of pid: Int32) -> Int32? {
        first { $0.th32ProcessID == DWORD(bitPattern: pid) }.map { Int32(bitPattern: $0.th32ParentProcessID) }
    }

    /// Windows has no terminal devices.
    static func tty(of pid: Int32) -> String? { nil }

    /// The executable's path; nil for processes that may not be opened.
    static func path(of pid: Int32) -> String? {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return nil }
        defer { CloseHandle(process) }
        var buffer = [WCHAR](repeating: 0, count: 32768)
        var length = DWORD(buffer.count)
        guard QueryFullProcessImageNameW(process, 0, &buffer, &length) else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }

    /// Whether a process whose name contains `fragment` runs, ignoring case, like `pgrep -i`.
    static func anyNamed(containing fragment: String) -> Bool {
        let needle = fragment.lowercased()
        return first { entry in
            let name = withUnsafeBytes(of: entry.szExeFile) {
                String(decoding: $0.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            return name.lowercased().contains(needle)
        } != nil
    }
}
#endif
