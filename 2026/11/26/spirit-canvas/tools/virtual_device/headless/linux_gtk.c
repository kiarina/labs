// Minimal normal Linux desktop embedder for comparison with flutter_tester.
#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <stdio.h>

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: runner ASSETS ICU_DATA\n");
    return 64;
  }
  if (!gtk_init_check(&argc, &argv)) {
    fprintf(stderr, "GTK could not open a display\n");
    return 2;
  }
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  if (g_strcmp0(g_getenv("PROBE_GPU"), "1") == 0) {
    fl_dart_project_set_enable_flutter_gpu(project, TRUE);
  }
  fl_dart_project_set_assets_path(project, argv[1]);
  fl_dart_project_set_icu_data_path(project, argv[2]);
  GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(window), 320, 240);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(fl_view_new(project)));
  gtk_widget_show_all(window);
  gtk_main();
  return 0;
}
