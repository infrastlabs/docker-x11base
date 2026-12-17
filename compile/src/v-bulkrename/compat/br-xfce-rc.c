/* XfceRc 兼容实现：GKeyFile 落盘 ~/.config/<resource>（与 xfce4 路径语义一致）。
 * 只实现 bulk-rename 用到的读写 API。 */
#include <gtk/gtk.h>
#include <string.h>

#include "br-compat.h"

struct _BrXfceRc
{
  GKeyFile *key_file;
  gchar    *filename;
  gchar    *group;      /* 当前组 */
  gboolean  read_only;
  gboolean  dirty;
  gchar    *cached_value;   /* read_entry 返回值缓存（生命周期随 rc） */
};

static gchar *
br_rc_filename (XfceResourceType type,
                const gchar     *resource)
{
  const gchar *base;

  switch (type)
    {
    case XFCE_RESOURCE_CONFIG:
      base = g_get_user_config_dir ();
      break;
    case XFCE_RESOURCE_CACHE:
      base = g_get_user_cache_dir ();
      break;
    case XFCE_RESOURCE_DATA:
    default:
      base = g_get_user_data_dir ();
      break;
    }

  return g_build_filename (base, resource, NULL);
}

BrXfceRc *
xfce_rc_config_open (XfceResourceType type,
                     const gchar     *resource,
                     gboolean         read_only)
{
  BrXfceRc *rc;
  gchar    *dir;

  rc = g_new0 (BrXfceRc, 1);
  rc->key_file = g_key_file_new ();
  rc->filename = br_rc_filename (type, resource);
  rc->read_only = read_only;

  if (!g_key_file_load_from_file (rc->key_file, rc->filename, G_KEY_FILE_NONE, NULL)
      && !read_only)
    {
      /* 文件不存在：确保目录存在，后续写入时创建 */
      dir = g_path_get_dirname (rc->filename);
      g_mkdir_with_parents (dir, 0755);
      g_free (dir);
    }

  return rc;
}

void
xfce_rc_close (BrXfceRc *rc)
{
  if (rc == NULL)
    return;

  if (!rc->read_only && rc->dirty)
    {
      gsize len = 0;
      gchar *data = g_key_file_to_data (rc->key_file, &len, NULL);
      if (data != NULL)
        {
          g_file_set_contents (rc->filename, data, len, NULL);
          g_free (data);
        }
    }

  g_key_file_free (rc->key_file);
  g_free (rc->filename);
  g_free (rc->group);
  g_free (rc->cached_value);
  g_free (rc);
}

void
xfce_rc_set_group (BrXfceRc    *rc,
                   const gchar *group)
{
  g_return_if_fail (rc != NULL);
  g_free (rc->group);
  g_free (rc->cached_value);
  rc->cached_value = NULL;
  rc->group = g_strdup (group != NULL ? group : "Configuration");
}

const gchar *
xfce_rc_read_entry_untranslated (BrXfceRc    *rc,
                                 const gchar *key,
                                 const gchar *fallback)
{
  gchar *value;

  g_return_val_if_fail (rc != NULL && key != NULL, fallback);

  value = g_key_file_get_string (rc->key_file,
                                 rc->group != NULL ? rc->group : "Configuration",
                                 key, NULL);
  if (value == NULL)
    return fallback;

  /* 缓存到 rc 内，保证返回指针生命周期与 rc 一致（上游同样返回内部字符串） */
  g_free (rc->cached_value);
  rc->cached_value = value;
  return rc->cached_value;
}

gchar **
xfce_rc_get_entries (BrXfceRc    *rc,
                     const gchar *group)
{
  g_return_val_if_fail (rc != NULL, NULL);
  return g_key_file_get_keys (rc->key_file,
                              group != NULL ? group : "Configuration",
                              NULL, NULL);
}

void
xfce_rc_write_entry (BrXfceRc    *rc,
                     const gchar *key,
                     const gchar *value)
{
  g_return_if_fail (rc != NULL && key != NULL);

  g_key_file_set_string (rc->key_file,
                         rc->group != NULL ? rc->group : "Configuration",
                         key, value != NULL ? value : "");
  rc->dirty = TRUE;
}

void
xfce_rc_delete_group (BrXfceRc    *rc,
                      const gchar *group,
                      gboolean     global)
{
  g_return_if_fail (rc != NULL && group != NULL);
  g_key_file_remove_group (rc->key_file, group, NULL);
  rc->dirty = TRUE;
}

/* xfce4 帮助：standalone 无帮助文档，直接提示 */
void
xfce_dialog_show_help (GtkWindow   *parent,
                       const gchar *component,
                       const gchar *page,
                       const gchar *offset)
{
  GtkWidget *dialog;

  dialog = gtk_message_dialog_new (parent,
                                   GTK_DIALOG_DESTROY_WITH_PARENT,
                                   GTK_MESSAGE_INFO,
                                   GTK_BUTTONS_OK,
                                   "%s", "Documentation is not available in this standalone build.");
  gtk_window_set_title (GTK_WINDOW (dialog), "Bulk Rename");
  gtk_dialog_run (GTK_DIALOG (dialog));
  gtk_widget_destroy (dialog);
}
