// Native guest, deliberately independent of Casket. No host commands required.
#include <arpa/inet.h>
#include <assert.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void write_file(const char *name, const char *data) {
    FILE *f = fopen(name, "w");
    assert(f && fputs(data, f) >= 0 && fclose(f) == 0);
}

static void original(const char *path) {
    char buf[64];
    FILE *f = fopen(path, "r");
    assert(f && fgets(buf, sizeof buf, f) && !strcmp(buf, "input"));
    fclose(f);
}

static void check_empty(const char *path) {
    DIR *d = opendir(path);
    assert(d);
    struct dirent *e;
    while ((e = readdir(d))) {
        assert(!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."));
    }
    closedir(d);
}

int main(int argc, char **argv, char **env) {
    assert(argc == 16);
    const char *mode = argv[1], *out = argv[2], *dev = argv[3];
    check_empty(out);
    check_empty(dev);
    write_file(argv[4], "first");
    if (!strcmp(mode, "cancel")) {
        pid_t pid = fork();
        assert(pid >= 0);
        if (!pid) {
            sleep(2);
            puts("survived cancellation");
            return 1;
        }
        puts("ready");
        fflush(stdout);
        sleep(8);
        return 1;
    }
    if (!strcmp(mode, "connect")) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in addr = {.sin_family = AF_INET,
                                   .sin_port = htons(atoi(argv[15])),
                                   .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
        return fd >= 0 && connect(fd, (void *)&addr, sizeof addr) == 0 ? 0 : 9;
    }
    if (strcmp(mode, "check")) return atoi(mode);

    char cwd[4096], link[80] = {0};
    assert(!strcmp(argv[0], argv[5]));
    assert(getcwd(cwd, sizeof cwd) && !strcmp(cwd, argv[6]));
    assert(!strcmp(argv[7], "literal $HOME ${X} *") && !*argv[8]);
    assert(!strncmp(argv[9], "--header=", 9));
    assert(!strcmp(argv[9] + 9, getenv("HEADER")));
    assert(!strcmp(argv[10], getenv("HOME")));
    assert(!strcmp(argv[11], getenv("TMPDIR")));
    assert(!strcmp(getenv("LITERAL"), "$HOME"));
    int count = 0;
    while (env[count]) count++;
    assert(count == 4 && !getenv("out") && !getenv("LEAK") && !getenv("PATH"));
    check_empty(argv[10]);
    check_empty(argv[11]);
    original(argv[12]);
    original(argv[13]);
    assert(!fopen(argv[12], "a") && !fopen(argv[13], "a"));
    assert(!fopen(argv[14], "r"));
    struct stat st;
    assert(!stat("dir/data file", &st) && st.st_mtime == 0);
    assert(!stat("helper", &st) && (st.st_mode & 0100));
    assert(readlink("link", link, sizeof link - 1) > 0 && !strcmp(link, "dir/data file"));
    original("link");
    write_file("link", "changed");
    write_file("dir/generated", "generated");
    original(argv[12]);

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd >= 0) {
        struct sockaddr_in addr = {.sin_family = AF_INET,
                                   .sin_port = htons(atoi(argv[15])),
                                   .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
        assert(connect(fd, (void *)&addr, sizeof addr) == -1);
        close(fd);
    }
    write_file(argv[9] + 9, "second");
    puts("done");
    return 0;
}