#include "my_application.h"

int main(int argc, char** argv) {
  g_set_prgname("tech.taicheng.keeva");
  g_set_application_name("Keeva");
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
