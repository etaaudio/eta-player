// Pictures of the Mix page on real Windows, with a stand-in for eta-send and the made-up library. shots.exe <eta-player.exe>, with C:\Demo Music and the folder data\ETA here
#include <winsock2.h>
#include <afunix.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static char q[200000], track[600]; static int idx = -1, cnt; static ULONGLONG t0; static double base_;
static DWORD WINAPI serve(void *l)
{
    static char a[3000];
    for (;;) {
        SOCKET s = accept((SOCKET)l, NULL, NULL); int n = 0, k;
        while (n < (int)sizeof q - 1 && (k = recv(s, q + n, (int)sizeof q - 1 - n, 0)) > 0 && q[(n += k) - 1] != '\n') {}
        q[n ? n - 1 : 0] = 0;
        if (!strcmp(q, "status")) {
            char p[900] = "null";
            if (idx >= 0) snprintf(p, sizeof p, "{\"state\":\"playing\",\"track\":\"%s\",\"index\":%d,\"count\":%d,\"format\":\"S16\",\"rate\":44100,\"position_s\":%.1f,\"duration_s\":263,\"bit_perfect\":true}", track, idx, cnt, base_ + (double)(GetTickCount64() - t0) / 1000);
            snprintf(a, sizeof a, "{\"ok\":true,\"state\":\"STREAMING\",\"paired\":true,\"receiver\":\"Listening Room\",\"dac\":\"USB DAC\",\"peer_id\":\"aa\",\"buffer_ms\":50,\"buffer_min_ms\":1.5,\"cycle_setting_us\":500,\"dither\":\"auto\",\"dsd\":\"auto\",\"crossfeed\":\"off\",\"sender_mode\":\"normal\",\"group\":null,\"rx_waiting\":[],\"player\":%s}\n", p);
        } else if (!strcmp(q, "peers")) strcpy(a, "{\"ok\":true,\"paired\":{\"id\":\"aa\",\"name\":\"Listening Room\"},\"group\":[{\"id\":\"aa\",\"name\":\"Listening Room\"}],\"seen\":[]}\n");
        else {
            strcpy(a, "{\"ok\":true}\n");
            if (!strncmp(q, "play files ", 11)) {
                int i = 0, to = atoi(q + 11); char *v = strtok(q, "\t"); idx = -1;
                for (cnt = 0; (v = strtok(NULL, "\t")); i++, cnt++) if (i == to) snprintf(track, sizeof track, "%s", strrchr(v, '\\') + 1);
                idx = to; t0 = GetTickCount64(); base_ = 63;
            } else if (!strcmp(q, "play stop")) idx = -1;
        }
        send(s, a, (int)strlen(a), 0); closesocket(s);
    }
}
static void shot(HWND h, const char *name)
{
    RECT r; GetWindowRect(h, &r); r.left += 8; r.right -= 8; r.bottom -= 8;   /* the invisible frame */
    int w = r.right - r.left, t = r.bottom - r.top;
    HDC s = GetDC(NULL), m = CreateCompatibleDC(s); HBITMAP b = CreateCompatibleBitmap(s, w, t); SelectObject(m, b); BitBlt(m, 0, 0, w, t, s, r.left, r.top, SRCCOPY);
    BITMAPINFOHEADER i = { sizeof i, w, -t, 1, 32, BI_RGB, 0, 0, 0, 0, 0 }; char *d = malloc((size_t)w * t * 4); GetDIBits(m, b, 0, t, d, (BITMAPINFO *)&i, DIB_RGB_COLORS);
    BITMAPFILEHEADER f = { 0x4D42, 54 + (DWORD)w * t * 4, 0, 0, 54 }; FILE *o = fopen(name, "wb"); fwrite(&f, 1, 14, o); fwrite(&i, 1, 40, o); fwrite(d, 1, (size_t)w * t * 4, o); fclose(o);
    printf("%s %dx%d\n", name, w, t); fflush(stdout);
}
static void click(HWND h, int x, int y) { PostMessageW(h, WM_MOUSEMOVE, 0, MAKELPARAM(x, y)); PostMessageW(h, WM_LBUTTONDOWN, 0, MAKELPARAM(x, y)); PostMessageW(h, WM_LBUTTONUP, 0, MAKELPARAM(x, y)); Sleep(300); PostMessageW(h, WM_MOUSEMOVE, 0, MAKELPARAM(620, 300)); }
static PROCESS_INFORMATION it;
static HWND start(const char *exe, int play, int w, int t)
{
    idx = -1;
    STARTUPINFOA s = { .cb = sizeof s };
    char c[600]; snprintf(c, sizeof c, "\"%s\"", exe);
    if (!CreateProcessA(NULL, c, NULL, NULL, FALSE, 0, NULL, NULL, &s, &it)) { printf("no player %lu\n", GetLastError()); exit(1); }
    HWND h = NULL; for (int i = 0; i < 200 && !(h = FindWindowW(L"ETAPlayer", NULL)); i++) Sleep(50);
    SetWindowPos(h, HWND_TOPMOST, 40, 20, w, t, 0); SetForegroundWindow(h); SetCursorPos(1900, 1060);
    Sleep(9000);
    if (play) { PostMessageW(h, WM_KEYDOWN, VK_SPACE, 1); Sleep(3500); }
    return h;
}
static void stop(void) { TerminateProcess(it.hProcess, 0); WaitForSingleObject(it.hProcess, 5000); Sleep(500); }
static void look(DWORD light) { RegSetKeyValueA(HKEY_CURRENT_USER, "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "AppsUseLightTheme", REG_DWORD, &light, 4); }
int main(int argc, char **argv)
{
    WSADATA w; WSAStartup(MAKEWORD(2, 2), &w);
    char dir[MAX_PATH], sock[MAX_PATH + 40]; if (argc < 2) return 2;
    GetFullPathNameA("data", MAX_PATH, dir, NULL); SetEnvironmentVariableA("LOCALAPPDATA", dir);
    struct sockaddr_un a = { .sun_family = AF_UNIX }; snprintf(sock, sizeof sock, "%s\\ETA\\eta-send.sock", dir); strcpy(a.sun_path, sock);
    SOCKET l = socket(AF_UNIX, SOCK_STREAM, 0); if (bind(l, (void *)&a, sizeof a) || listen(l, 8)) { printf("no socket %d\n", WSAGetLastError()); return 2; }
    CreateThread(NULL, 0, serve, (void *)l, 0, NULL);
    system("rmdir /s /q keep 2>nul & xcopy /e /i /q data\\ETA keep >nul");
    HWND h;
    look(1); h = start(argv[1], 1, 1256, 839); shot(h, "light.bmp");
    RECT c; GetClientRect(h, &c); click(h, c.right - 256, 26); Sleep(1200); shot(h, "rings-in-bar.bmp"); stop();
    look(0); h = start(argv[1], 1, 1256, 839); shot(h, "dark.bmp"); stop();
    h = start(argv[1], 1, 1056, 639); GetClientRect(h, &c); click(h, c.right - 78, 26); Sleep(1500); shot(h, "smallest-receiver.bmp"); stop();
    look(1); remove("data\\ETA\\listening.jsonl"); remove("data\\ETA\\mix.txt"); remove("data\\ETA\\last.txt");
    h = start(argv[1], 0, 1256, 839); shot(h, "first-start.bmp"); stop();
    remove("data\\ETA\\mix.txt"); remove("data\\ETA\\library.txt"); remove("data\\ETA\\library.json");
    h = start(argv[1], 0, 1256, 839); shot(h, "empty.bmp"); stop();
    return 0;
}
