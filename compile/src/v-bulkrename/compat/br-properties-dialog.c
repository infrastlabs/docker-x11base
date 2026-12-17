/* Properties 对话框兼容实现：standalone 版属性框（单/多文件）。
 * 上游 thunar-properties-dialog.c 依赖 thunar 主程序大量内部（缩略图/权限页/设备页），
 * 这里给等价的最小属性框：名称 / 类型 / 大小 / 修改时间 / 权限 / 位置。 */
#include <gtk/gtk.h>
#include <sys/stat.h>
#include <time.h>

#include "br-compat.h"
#include "thunar/thunar-file.h"
#include "thunar/thunar-properties-dialog.h"

typedef struct
{
  GtkWidget *dialog;
  GtkWidget *table;
} BrPropertiesDialog;

/* ---------- 小工具：可读大小 / 权限 ---------- */

static gchar *
br_format_size (guint64 size)
{
  if (size >= 1024ULL * 1024 * 1024)
    return g_strdup_printf ("%.1f GB", (double) size / (1024.0 * 1024 * 1024));
  if (size >= 1024ULL * 1024)
    return g_strdup_printf ("%.1f MB", (double) size / (1024.0 * 1024));
  if (size >= 1024ULL)
    return g_strdup_printf ("%.1f kB", (double) size / 1024.0);
  return g_strdup_printf ("%" G_GUINT64_FORMAT " bytes", size);
}

static gchar *
br_format_time (guint64 secs)
{
  time_t    t = (time_t) secs;
  struct tm tm;

  if (secs == 0)
    return g_strdup ("-");

  localtime_r (&t, &tm);
  return g_strdup_printf ("%04d-%02d-%02d %02d:%02d:%02d",
                          tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
                          tm.tm_hour, tm.tm_min, tm.tm_sec);
}

static gchar *
br_format_mode (GFileInfo *info)
{
  guint32 mode;
  gchar   perms[10 + 1];
  guint   i;
  static const gchar bits[9] = { 'r','w','x','r','w','x','r','w','x' };

  if (info == NULL || !g_file_info_has_attribute (info, G_FILE_ATTRIBUTE_UNIX_MODE))
    return g_strdup ("-");

  mode = g_file_info_get_attribute_uint32 (info, G_FILE_ATTRIBUTE_UNIX_MODE);
  perms[0] = S_ISDIR (mode) ? 'd' : (S_ISLNK (mode) ? 'l' : '-');
  for (i = 0; i < 9; i++)
    perms[i + 1] = (mode & (1 << (8 - i))) ? bits[i] : '-';
  perms[10] = '\0';
  return g_strdup (perms);
}

/* 多选时：总大小 / 文件数 */
static void
br_props_add_row (GtkWidget   *table,
                  guint        row,
                  const gchar *label,
                  const gchar *value)
{
  GtkWidget *l = gtk_label_new (label);
  GtkWidget *v = gtk_label_new (value != NULL ? value : "-");

  gtk_misc_set_alignment (GTK_MISC (l), 0.0f, 0.5f);
  gtk_misc_set_alignment (GTK_MISC (v), 0.0f, 0.5f);
  gtk_label_set_selectable (GTK_LABEL (v), TRUE);
  gtk_table_attach (GTK_TABLE (table), l, 0, 1, row, row + 1, GTK_FILL, GTK_FILL, 6, 3);
  gtk_table_attach (GTK_TABLE (table), v, 1, 2, row, row + 1, GTK_FILL | GTK_EXPAND, GTK_FILL, 6, 3);
}

GtkWidget *
thunar_properties_dialog_new (GtkWindow *parent)
{
  BrPropertiesDialog *props;
  GtkWidget          *vbox;
  GtkWidget          *swin;

  props = g_new0 (BrPropertiesDialog, 1);
  props->dialog = gtk_dialog_new_with_buttons ("Properties",
                                              parent,
                                              GTK_DIALOG_DESTROY_WITH_PARENT,
                                              GTK_STOCK_CLOSE, GTK_RESPONSE_CLOSE,
                                              NULL);
  gtk_window_set_default_size (GTK_WINDOW (props->dialog), 420, 240);
  gtk_window_set_resizable (GTK_WINDOW (props->dialog), FALSE);

  vbox = gtk_vbox_new (FALSE, 0);
  gtk_container_set_border_width (GTK_CONTAINER (vbox), 8);
  gtk_box_pack_start (GTK_BOX (gtk_dialog_get_content_area (GTK_DIALOG (props->dialog))),
                      vbox, TRUE, TRUE, 0);

  props->table = gtk_table_new (7, 2, FALSE);
  gtk_box_pack_start (GTK_BOX (vbox), props->table, TRUE, TRUE, 0);

  gtk_widget_show_all (props->dialog);

  /* 关闭后释放 */
  g_object_set_data_full (G_OBJECT (props->dialog), "br-props", props, g_free);

  g_signal_connect_swapped (props->dialog, "response",
                            G_CALLBACK (gtk_widget_destroy), props->dialog);

  return (ThunarPropertiesDialog *) props->dialog;
}

void
thunar_properties_dialog_set_files (ThunarPropertiesDialog *dialog,
                                    GList                  *files)
{
  BrPropertiesDialog *props;
  GList              *lp;
  GtkWidget          *table;
  guint               row = 0;
  gchar              *name = NULL;
  gchar              *type = NULL;
  gchar              *location = NULL;
  gchar              *size_str = NULL;
  gchar              *mtime_str = NULL;
  gchar              *mode_str = NULL;
  guint64             total_size = 0;
  guint               n_files = 0;

  props = g_object_get_data (G_OBJECT (dialog), "br-props");
  if (props == NULL)
    return;

  table = props->table;

  /* 清空旧行 */
  {
    GList *children = gtk_container_get_children (GTK_CONTAINER (table));
    GList *c;
    for (c = children; c != NULL; c = c->next)
      gtk_widget_destroy (GTK_WIDGET (c->data));
    g_list_free (children);
  }

  for (lp = files; lp != NULL; lp = lp->next)
    n_files++;

  if (n_files == 1)
    {
      ThunarFile *file = files->data;
      GFileInfo  *info = thunar_file_get_info (file);
      gchar      *content_type = thunar_file_get_content_type (file);

      name = g_strdup (thunar_file_get_display_name (file));
      type = content_type != NULL ? g_content_type_get_description (content_type) : g_strdup ("-");
      {
        GFile *parent = g_file_get_parent (thunar_file_get_file (file));
        location = parent != NULL ? g_file_get_path (parent) : NULL;
        if (location == NULL)
          location = g_strdup ("-");
        if (parent != NULL)
          g_object_unref (parent);
      }
      size_str = br_format_size (info != NULL
                                 ? g_file_info_get_size (info) : 0);
      mtime_str = br_format_time (thunar_file_get_date (file, THUNAR_FILE_DATE_MODIFIED));
      mode_str = br_format_mode (info);
      g_free (content_type);
    }
  else
    {
      guint64 last_mtime = 0;
      name = g_strdup_printf ("%u files", n_files);
      type = g_strdup ("Multiple files");
      location = g_strdup ("-");
      for (lp = files; lp != NULL; lp = lp->next)
        {
          ThunarFile *file = lp->data;
          GFileInfo  *info = thunar_file_get_info (file);
          guint64     mt;

          if (info != NULL)
            total_size += g_file_info_get_size (info);
          mt = thunar_file_get_date (file, THUNAR_FILE_DATE_MODIFIED);
          if (mt > last_mtime)
            last_mtime = mt;
        }
      size_str = br_format_size (total_size);
      mtime_str = br_format_time (last_mtime);
      mode_str = g_strdup ("-");
    }

  br_props_add_row (table, row++, _("Name:"), name);
  br_props_add_row (table, row++, _("Type:"), type);
  br_props_add_row (table, row++, _("Size:"), size_str);
  br_props_add_row (table, row++, _("Modified:"), mtime_str);
  br_props_add_row (table, row++, _("Permissions:"), mode_str);
  br_props_add_row (table, row++, _("Location:"), location);

  gtk_widget_show_all (table);

  g_free (name);
  g_free (type);
  g_free (location);
  g_free (size_str);
  g_free (mtime_str);
  g_free (mode_str);
}
