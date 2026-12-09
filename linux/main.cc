#include <cstdio>
#include <unistd.h>

#include "my_application.h"

int main(int argc, char** argv) {
  MyApplication* app = my_application_new();
  int status = g_application_run(G_APPLICATION(app), argc, argv);
  g_object_unref(app);

  fflush(nullptr);
  _exit(status);
}
