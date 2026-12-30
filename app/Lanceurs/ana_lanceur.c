// ana_lanceur — le programme principal de l'app d'aide « VoiceAction Ana » (07/12/2026).
//
// Pourquoi un vrai programme et plus un script : relecture du premier démarrage réel d'Ana depuis l'app. Une app dont
// le programme principal est un script shell n'est pas vue par le Mac comme « VoiceAction Ana » : ses demandes
// d'autorisation (le micro) partent au nom de /bin/sh ou du Python, que le Mac refuse sans rien demander. Ce petit
// programme compilé EST l'app d'aide : il lance le Python d'Ana comme programme ENFANT (il reste le responsable que le
// Mac voit, avec le texte du micro de son Info.plist), lui donne le chemin des programmes de Homebrew, écrit le journal,
// transmet l'arrêt (SIGTERM, SIGINT, SIGHUP) et se termine avec le code de sortie d'Ana.
//
// Usage (par VoiceAction, via les services du Mac) : ana_lanceur <dossier d'Ana> <python> <journal> <page de l'écran>

#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static volatile pid_t child = 0;

static void forward(int sig) {
    if (child > 0) kill(child, sig);
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage : %s <dossier d'Ana> <python> <journal> <page de l'écran>\n", argv[0]);
        return 64;
    }
    const char *ana = argv[1], *python = argv[2], *journal = argv[3], *page = argv[4];
    const char *home = getenv("HOME");
    char path[2048];
    snprintf(path, sizeof path, "/opt/homebrew/bin:/usr/local/bin:%s/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin", home ? home : "");
    setenv("PATH", path, 1);
    setenv("LANG", "fr_FR.UTF-8", 1);
    setenv("ANA_PAGE_ECRAN", page, 1);
    if (chdir(ana) != 0) {
        perror("dossier d'Ana");
        return 66;
    }
    int fd = open(journal, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        char quand[64];
        time_t t = time(NULL);
        strftime(quand, sizeof quand, "%Y-%m-%d %H:%M:%S", localtime(&t));
        dprintf(fd, "\n=== %s : lancée par VoiceAction\n", quand);
    }
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    if (fd >= 0) {
        posix_spawn_file_actions_adddup2(&actions, fd, 1);
        posix_spawn_file_actions_adddup2(&actions, fd, 2);
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = forward;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);
    char *args[] = {(char *)python, "-I", "-B", "integration/lancer_ana.py", "chef/lia.py", "--fond", NULL};
    pid_t pid;
    int erreur = posix_spawn(&pid, python, &actions, NULL, args, environ);
    posix_spawn_file_actions_destroy(&actions);
    if (erreur != 0) {
        if (fd >= 0) dprintf(fd, "LanceurError: le Python d'Ana n'a pas démarré (%s)\n", strerror(erreur));
        return 69;
    }
    child = pid;
    int statut = 0;
    while (waitpid(pid, &statut, 0) < 0) {
        /* interrompu par un signal transmis : on attend toujours la fin d'Ana */
    }
    if (WIFEXITED(statut)) return WEXITSTATUS(statut);
    if (WIFSIGNALED(statut)) return 128 + WTERMSIG(statut);
    return 1;
}
