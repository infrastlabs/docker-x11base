/* bulk-rename standalone 入口：
 * 解析命令行文件/目录 → 转 ThunarFile → 打开 renamer 对话框（standalone=TRUE）。
 *
 * 用法：
 *   bulk-rename [FILE|DIR...]
 *   无参数时打开空对话框（可后续 "Add Files" 选择）。
 */
#include <gtk/gtk.h>
#include <glib/gi18n.h>
#include <string.h>
#include <stdlib.h>

#include "config.h"

#include "br-compat.h"
#include "thunar/thunar-file.h"

/* sbr 枚举类型（上游由 thunarx plugin init 调用注册；standalone 需显式调用） */
void thunar_sbr_register_enum_types (gpointer plugin);

/* thunar-renamer-dialog.h 中声明的入口（上游签名） */
void thunar_show_renamer_dialog (gpointer     parent,
                                 ThunarFile  *current_directory,
                                 GList       *files,
                                 gboolean     standalone,
                                 const gchar *startup_id);

static void
br_usage (void)
{
  g_printerr ("Usage: bulk-rename [FILE|DIRECTORY...]\n");
}

int
main (int    argc,
      char **argv)
{
  GList     *files = NULL;
  GFile     *current_directory = NULL;
  ThunarFile *current_dir_file = NULL;
  GError    *error = NULL;
  gint       n;

  /* i18n：上游 thunar 用 xfce_textdomain(GETTEXT_PACKAGE, PACKAGE_LOCALE_DIR)，
   * standalone 无 libxfce4util，直接调 glib 的 bindtextdomain 等价实现。
   * 域名沿用 "Thunar"（po/ 里的翻译就是 Thunar 域）。 */
  bindtextdomain (GETTEXT_PACKAGE, PACKAGE_LOCALE_DIR);
  bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
  textdomain (GETTEXT_PACKAGE);

  gtk_init (&argc, &argv);

  /* 注册 sbr 的 6 个枚举类型（renamer 的 mode 属性依赖它们） */
  thunar_sbr_register_enum_types (NULL);

  if (argc > 1 && (g_strcmp0 (argv[1], "--help") == 0 || g_strcmp0 (argv[1], "-h") == 0))
    {
      br_usage ();
      return EXIT_SUCCESS;
    }

  for (n = 1; n < argc; n++)
    {
      GFile      *gfile;
      ThunarFile *file;

      gfile = g_file_new_for_commandline_arg (argv[n]);
      file = thunar_file_get (gfile, &error);
      if (file == NULL)
        {
          g_printerr ("bulk-rename: cannot access '%s': %s\n",
                      argv[n], error != NULL ? error->message : "unknown error");
          g_clear_error (&error);
          g_object_unref (gfile);
          continue;
        }

      /* 目录记为 current-directory（Add Files 默认目录），文件加入列表 */
      if (thunar_file_is_directory (file) && current_dir_file == NULL)
        current_dir_file = file;
      else
        files = g_list_append (files, file);

      g_object_unref (gfile);
    }

  if (current_dir_file != NULL)
    current_directory = g_object_ref (thunar_file_get_file (current_dir_file));

  thunar_show_renamer_dialog (NULL,
                              current_dir_file,
                              files,
                              TRUE,
                              NULL);

  g_list_free_full (files, g_object_unref);
  if (current_dir_file != NULL)
    g_object_unref (current_dir_file);
  if (current_directory != NULL)
    g_object_unref (current_directory);

  gtk_main ();

  return EXIT_SUCCESS;
}
