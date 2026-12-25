#include <climits>
#include <cstdlib>
#include <cstdio>
int main(int argc, char** argv)
{
    int bug = argc > 1 ? std::atoi(argv[1]) : 0;
    if (bug == 1) { volatile char* p = new char[10]; p[0] = 1; p = nullptr; }
    if (bug == 2) { volatile int x = INT_MAX; x = x + argc; std::printf("%d\n", x); }
    return bug == 3 ? 1 : 0;
}
