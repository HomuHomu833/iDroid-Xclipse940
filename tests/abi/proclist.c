// SPDX-License-Identifier: GPL-3.0-or-later

// sysctl KERN_PROC lists the processes of a selection as struct kinfo_proc: ps, pgrep,
// killall and top read the process table so. Recorded: the length asked without a
// buffer, whether the caller, its parent and a child of its own are listed (and as what),
// the selections by user, real user and process group, and what a buffer too small for
// the whole list gets.
#include "abi.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

static struct kinfo_proc* list(int op, int arg, size_t* count, int* err) {
  int mib[4] = {CTL_KERN, KERN_PROC, op, arg};
  size_t len = 0;
  *err = sysctl(mib, op == KERN_PROC_ALL ? 3 : 4, 0, &len, 0, 0) == 0 ? 0 : errno;
  struct kinfo_proc* kp = malloc(len + sizeof *kp);
  *err = sysctl(mib, op == KERN_PROC_ALL ? 3 : 4, kp, &len, 0, 0) == 0 ? 0 : errno;
  *count = len / sizeof *kp;
  return kp;
}

static const struct kinfo_proc* find(const struct kinfo_proc* kp, size_t n, pid_t pid) {
  for (size_t i = 0; i < n; i++)
    if (kp[i].kp_proc.p_pid == pid) return &kp[i];
  return 0;
}

int main(int argc, char** argv) {
  (void)argc; (void)argv;
  int mib[3] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
  size_t len = 0;
  REC("all, length asked", "%d errno %d", sysctl(mib, 3, 0, &len, 0, 0), errno);
  REC("all, length is whole kinfo_procs", "%d", len > 0 && len % sizeof(struct kinfo_proc) == 0);
  REC("kinfo_proc size", "%zu", sizeof(struct kinfo_proc));

  int pfd[2];
  pipe(pfd);
  pid_t child = fork();
  if (child == 0) {
    char c;
    close(pfd[1]);
    read(pfd[0], &c, 1);  // until the parent has looked
    _exit(0);
  }
  close(pfd[0]);

  size_t n;
  int err;
  struct kinfo_proc* kp = list(KERN_PROC_ALL, 0, &n, &err);
  REC("all", "errno %d", err);
  REC("all, more than three", "%d", n > 3);
  const struct kinfo_proc* me = find(kp, n, getpid());
  REC("all, lists the caller", "%d", me != 0);
  if (me) {
    REC("caller, p_comm", "%s", me->kp_proc.p_comm);
    REC("caller, e_ppid is its parent", "%d", me->kp_eproc.e_ppid == getppid());
    REC("caller, e_pgid", "%d", me->kp_eproc.e_pgid == getpgrp());
    REC("caller, uid", "%d", me->kp_eproc.e_ucred.cr_uid == geteuid());
    REC("caller, ruid", "%d", me->kp_eproc.e_pcred.p_ruid == getuid());
    REC("caller, p_stat", "%d", me->kp_proc.p_stat);
  }
  REC("all, lists the parent", "%d", find(kp, n, getppid()) != 0);
  const struct kinfo_proc* ch = find(kp, n, child);
  REC("all, lists the child", "%d", ch != 0);
  if (ch) REC("child, e_ppid is the caller", "%d", ch->kp_eproc.e_ppid == getpid());
  REC("all, lists launchd", "%d", find(kp, n, 1) != 0);
  free(kp);

  kp = list(KERN_PROC_UID, geteuid(), &n, &err);
  int all_mine = 1;
  for (size_t i = 0; i < n; i++) all_mine &= kp[i].kp_eproc.e_ucred.cr_uid == geteuid();
  REC("uid", "errno %d lists the caller %d all of the uid %d", err, find(kp, n, getpid()) != 0, all_mine);
  free(kp);
  kp = list(KERN_PROC_RUID, getuid(), &n, &err);
  int all_ruid = 1;
  for (size_t i = 0; i < n; i++) all_ruid &= kp[i].kp_eproc.e_pcred.p_ruid == getuid();
  REC("ruid", "errno %d lists the caller %d all of the ruid %d", err, find(kp, n, getpid()) != 0, all_ruid);
  free(kp);
  kp = list(KERN_PROC_PGRP, getpgrp(), &n, &err);
  REC("pgrp", "errno %d lists the caller %d the child %d", err, find(kp, n, getpid()) != 0,
      find(kp, n, child) != 0);
  free(kp);
  kp = list(KERN_PROC_UID, 4242, &n, &err);
  REC("uid nobody has", "errno %d count %zu", err, n);
  free(kp);

  // Room for one process only.
  struct kinfo_proc one[2];
  len = sizeof one[0];
  errno = 0;
  int r = sysctl(mib, 3, one, &len, 0, 0);
  REC("all into one", "%d errno %d length %zu", r, errno, len);

  close(pfd[1]);
  int st;
  waitpid(child, &st, 0);
  ABI_END();
  return 0;
}
