#define _CRT_SECURE_NO_WARNINGS
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "failed: %s, line %d, Win32 %lu\n", #c, __LINE__, GetLastError()); return 21; } } while(0)

static int can_open(const wchar_t *file, DWORD access, DWORD mode) {
    HANDLE h = CreateFileW(file, access, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                           mode, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    CloseHandle(h);
    return 1;
}

static int write_text(const wchar_t *file, const char *value) {
    FILE *fp = _wfopen(file, L"wb");
    return fp && fputs(value, fp) >= 0 && fclose(fp) == 0;
}

static int worker(const wchar_t *path, const wchar_t *mode) {
    wchar_t exe[1024], cmd[2048];
    CHECK(GetModuleFileNameW(NULL, exe, 1024));
    swprintf(cmd, 2048, L"\"%ls\" child", exe);
    STARTUPINFOW si = {0};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi;
    CHECK(CreateProcessW(exe, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi));
    char pid[24];
    sprintf(pid, "%lu", pi.dwProcessId);
    CHECK(write_text(path, pid));
    printf("pid=%s\n", pid);
    fflush(stdout);
    if (!wcscmp(mode, L"hold")) Sleep(30000);
    return !wcscmp(mode, L"fail") ? 127 : 0;
}

static int network(int port) {
    WSADATA data;
    int startup = WSAStartup(MAKEWORD(2, 2), &data);
    printf("WSAStartup=%d\n", startup);
    CHECK(startup == 0);
    struct sockaddr_in host = {0};
    host.sin_family = AF_INET;
    host.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    host.sin_port = htons((unsigned short)port);
    SOCKET tcp = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    u_long nonblocking = 1;
    if (tcp != INVALID_SOCKET) CHECK(ioctlsocket(tcp, FIONBIO, &nonblocking) == 0);
    int connected = tcp == INVALID_SOCKET ? -1 : connect(tcp, (SOCKADDR*)&host, sizeof(host));
    int tcp_error = WSAGetLastError();
    printf("tcp: %d, WSA %d\n", connected, tcp_error);
    CHECK(connected == SOCKET_ERROR);
    CHECK(tcp_error == WSAEACCES);
    if (tcp != INVALID_SOCKET) closesocket(tcp);
    SOCKET udp = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    int sent = udp == INVALID_SOCKET ? -1 : sendto(udp, "x", 1, 0, (SOCKADDR*)&host, sizeof(host));
    int udp_error = WSAGetLastError();
    printf("udp: %d, WSA %d\n", sent, udp_error);
    CHECK(sent == SOCKET_ERROR && udp_error == WSAEACCES);
    // A second control on TEST-NET-1 (the fixture requires OS policy
    // denial, not just a timeout, a closed port or an offline host).
    host.sin_addr.s_addr = htonl(0xc0000201);
    if (udp != INVALID_SOCKET) {
        sent = sendto(udp, "x", 1, 0, (SOCKADDR*)&host, sizeof(host));
        CHECK(sent == SOCKET_ERROR && WSAGetLastError() == WSAEACCES);
    }
    closesocket(udp);
    WSACleanup();
    return 0;
}

// Launch in a new console group so the test can send CTRL_BREAK without
// signalling PowerShell. Read the PID from the nested worker's stdout.
static int cancel_test(wchar_t **argv) {
    SECURITY_ATTRIBUTES attrs = {sizeof(attrs), NULL, TRUE};
    HANDLE rx, tx;
    CHECK(CreatePipe(&rx, &tx, &attrs, 0));
    CHECK(SetHandleInformation(rx, HANDLE_FLAG_INHERIT, 0));
    STARTUPINFOW si = {0};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
    si.hStdOutput = tx;
    wchar_t cmd[4096];
    swprintf(cmd, 4096, L"\"%ls\" run \"%ls\" \"%ls\"", argv[2], argv[3], argv[4]);
    PROCESS_INFORMATION pi;
    CHECK(CreateProcessW(argv[2], cmd, NULL, NULL, TRUE, CREATE_NEW_PROCESS_GROUP, NULL, NULL, &si, &pi));
    CloseHandle(tx);
    DWORD n = 0;
    char line[64] = {0};
    CHECK(ReadFile(rx, line, sizeof(line)-1, &n, NULL));
    CHECK(!strncmp(line, "pid=", 4));
    HANDLE grandchild = OpenProcess(SYNCHRONIZE, FALSE, atoi(line+4));
    CHECK(grandchild);
    CHECK(GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pi.dwProcessId));
    CHECK(WaitForSingleObject(pi.hProcess, 10000) == WAIT_OBJECT_0);
    DWORD code;
    CHECK(GetExitCodeProcess(pi.hProcess, &code) && code == 130);
    CHECK(WaitForSingleObject(grandchild, 0) == WAIT_OBJECT_0);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    CloseHandle(grandchild);
    CloseHandle(rx);
    return 0;
}

int wmain(int argc, wchar_t **argv) {
    if (argc == 5 && !wcscmp(argv[1], L"cancel")) return cancel_test(argv);
    if (argc == 2 && !wcscmp(argv[1], L"winsock")) {
        WSADATA data;
        return WSAStartup(MAKEWORD(2, 2), &data);
    }
    if (argc == 2 && !wcscmp(argv[1], L"child")) { Sleep(30000); return 0; }
    if (argc == 5 && !wcscmp(argv[1], L"race")) {
        const char *id = !wcscmp(argv[4], L"left") ? "left" : "right";
        CHECK(write_text(argv[2], id));
        Sleep(150);
        CHECK(write_text(argv[3], id));
        return 0;
    }
    if (argc == 3) return worker(argv[2], argv[1]);
    CHECK(argc == 11);
    HANDLE token;
    DWORD yes = 0, size;
    CHECK(OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token));
    CHECK(GetTokenInformation(token, TokenIsAppContainer, &yes, sizeof(yes), &size) && yes);
    BYTE caps[512];
    CHECK(GetTokenInformation(token, TokenCapabilities, caps, sizeof(caps), &size));
    CHECK(((TOKEN_GROUPS *)caps)->GroupCount == 1);
    CloseHandle(token);
    BOOL in_job = FALSE;
    CHECK(IsProcessInJob(GetCurrentProcess(), NULL, &in_job) && in_job);
    CHECK(!_wgetenv(L"CASKET_HOST_LEAK") && !_wgetenv(L"PATH"));
    CHECK(!_wgetenv(L"LOCALAPPDATA") && !_wgetenv(L"TMP"));
    CHECK(_wgetenv(L"TEMP") && !wcsncmp(_wgetenv(L"TEMP"),argv[9],wcslen(_wgetenv(L"TEMP"))));
    CHECK(!wcscmp(argv[1], L"literal $HOME \"quoted\" \\") && !*argv[2]);
    CHECK(!wcscmp(argv[3], L"\u03bb"));
    CHECK(can_open(argv[4], GENERIC_READ, OPEN_EXISTING));
    CHECK(!can_open(argv[4], GENERIC_WRITE, OPEN_EXISTING));
    CHECK(!can_open(argv[5], GENERIC_WRITE, CREATE_NEW));
    CHECK(!can_open(argv[6], GENERIC_READ, OPEN_EXISTING));
    CHECK(!can_open(argv[6], GENERIC_WRITE, OPEN_EXISTING));
    CHECK(can_open(L"source.txt", GENERIC_READ, OPEN_EXISTING));
    CHECK(write_text(L"source.txt", "modified"));
    CHECK(write_text(L"generated.txt", "new"));
    CHECK(write_text(argv[7], "one"));
    CHECK(!wcsncmp(argv[8], L"--header=", 9) && write_text(argv[8]+9, "two"));
    CHECK(write_text(argv[9], "temp"));
    CHECK(!network(_wtoi(argv[10])));
    puts("isolated");
    return 0;
}
