// The commands that the tests run, in place of those of the Mac: TestTool.exe copy <from> <to>, tell <value> <file> <from> <to> (writes the value in the file, then
// copies), count <file> <from> <to> (adds a line to the file, then copies), nothing, fail.
#include <windows.h>

#include <cstdio>
#include <cwchar>

static bool Copy(const wchar_t *from, const wchar_t *to) { return CopyFileW(from, to, FALSE); }
static bool Write(const wchar_t *path, const wchar_t *how, const wchar_t *text) {
    FILE *file = _wfopen(path, how);
    if (!file) return false;
    fprintf(file, "%ls\n", text);
    return !fclose(file);
}

int wmain(int count, wchar_t **words) {
    const wchar_t *what = count > 1 ? words[1] : L"";
    if (!wcscmp(what, L"nothing")) return 0;
    if (!wcscmp(what, L"copy") && count >= 4) return Copy(words[2], words[3]) ? 0 : 1;
    if (!wcscmp(what, L"tell") && count >= 6) return Write(words[3], L"wb", words[2]) && Copy(words[4], words[5]) ? 0 : 1;
    if (!wcscmp(what, L"count") && count >= 5) return Write(words[2], L"ab", L"x") && Copy(words[3], words[4]) ? 0 : 1;
    fputs("Nothing here.\n", stderr);
    return 1;
}
