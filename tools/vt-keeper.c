/*
 * vt-keeper: hold tty1 in KD_GRAPHICS + VT_PROCESS so fbcon can never take
 * the DRM master away from seatd/weston. Same VT mechanism as fbclock
 * (KDSETMODE KD_GRAPHICS, VT_SETMODE VT_PROCESS with SIGUSR1/SIGUSR2 via
 * signalfd, acking VT_RELDISP/VT_ACKACQ) but draws nothing and just sleeps.
 *
 * Build (static, x86-64): xroot-gcc -static-pie -O2 -o vt-keeper vt-keeper.c
 * Deploy: /usr/local/bin/vt-keeper, service Before=weston, RemainAfterExit=no
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/signalfd.h>
#include <unistd.h>

int main(int argc, char **argv) {
    const char *tty = argc > 1 ? argv[1] : "/dev/tty1";
    sigset_t ss;
    struct sigaction sa;
    int ttyfd, sfd;

    /* Ignore SIGINT/SIGTERM is NOT what we want: systemd stop should kill us,
     * that's fine. We block the VT signals and consume them via signalfd. */
    sigemptyset(&ss);
    sigaddset(&ss, SIGUSR1);
    sigaddset(&ss, SIGUSR2);
    sigprocmask(SIG_BLOCK, &ss, NULL);

    ttyfd = open(tty, O_RDWR | O_NOCTTY);
    if (ttyfd < 0) { perror("open tty"); return 1; }

    sfd = signalfd(-1, &ss, SFD_CLOEXEC);
    if (sfd < 0) { perror("signalfd"); return 1; }

    if (ioctl(ttyfd, KDSETMODE, KD_GRAPHICS))
        perror("KDSETMODE KD_GRAPHICS");

    struct vt_mode vm;
    memset(&vm, 0, sizeof(vm));
    vm.mode = VT_PROCESS;
    vm.relsig = SIGUSR1;
    vm.acqsig = SIGUSR2;
    if (ioctl(ttyfd, VT_SETMODE, &vm))
        perror("VT_SETMODE VT_PROCESS");

    fprintf(stderr, "vt-keeper: %s held in KD_GRAPHICS+VT_PROCESS (pid %d)\n",
            tty, getpid());

    for (;;) {
        struct pollfd pfd = { .fd = sfd, .events = POLLIN };
        if (poll(&pfd, 1, -1) < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            break;
        }
        struct signalfd_siginfo si;
        if (read(sfd, &si, sizeof(si)) != sizeof(si)) {
            perror("read signalfd");
            break;
        }
        if (si.ssi_signo == SIGUSR1) {
            /* VT release request: ack so the switch proceeds */
            if (ioctl(ttyfd, VT_RELDISP, 1) < 0) perror("VT_RELDISP");
        } else if (si.ssi_signo == SIGUSR2) {
            /* VT acquired: ack */
            if (ioctl(ttyfd, VT_RELDISP, VT_ACKACQ) < 0) perror("VT_ACKACQ");
        }
    }
    return 0;
}