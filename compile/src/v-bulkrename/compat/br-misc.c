/* 杂项兼容实现：thunar-dialogs / thunar-gtk-extensions / thunar-gio-extensions /
 * thunar-util 中 bulk-rename 用到的函数，以及 thunar-enum-types 的枚举注册。 */
#include <gtk/gtk.h>
#include <string.h>
#include <strings.h>

#include "config.h"
#include "br-compat.h"
#include "thunar/thunar-enum-types.h"

/* ---------------- thunar-dialogs ---------------- */

void
thunar_dialogs_show_about (GtkWindow   *parent,
                           const gchar *title,
                           const gchar *format,
                           ...)
{
  gchar   *message;
  va_list  args;

  va_start (args, format);
  message = g_strdup_vprintf (format, args);
  va_end (args);

  gtk_show_about_dialog (parent,
                         "title", title != NULL ? title : "Bulk Rename",
                         "comments", message,
                         "program-name", "Bulk Rename",
                         "version", PACKAGE_VERSION_STRING,
                         NULL);
  g_free (message);
}

void
thunar_dialogs_show_error (gpointer     parent,
                           const GError *error,
                           const gchar *format,
                           ...)
{
  GtkWidget *dialog;
  GtkWindow *window = NULL;
  gchar     *message;
  va_list    args;

  va_start (args, format);
  message = g_strdup_vprintf (format, args);
  va_end (args);

  if (parent != NULL && GTK_IS_WINDOW (parent))
    window = GTK_WINDOW (parent);
  else if (parent != NULL && GTK_IS_WIDGET (parent))
    window = GTK_WINDOW (gtk_widget_get_toplevel (GTK_WIDGET (parent)));

  dialog = gtk_message_dialog_new (window,
                                   GTK_DIALOG_DESTROY_WITH_PARENT,
                                   GTK_MESSAGE_ERROR,
                                   GTK_BUTTONS_CLOSE,
                                   "%s", message);
  if (error != NULL)
    gtk_message_dialog_format_secondary_text (GTK_MESSAGE_DIALOG (dialog), "%s", error->message);

  gtk_dialog_run (GTK_DIALOG (dialog));
  gtk_widget_destroy (dialog);
  g_free (message);
}

/* ---------------- thunar-gtk-extensions ---------------- */

void
thunar_gtk_menu_run (GtkMenu            *menu,
                     gpointer            parent,
                     GtkMenuPositionFunc func,
                     gpointer            data,
                     guint               button,
                     guint32             activate_time)
{
  gtk_menu_popup (menu, NULL, NULL, func, data, button, activate_time);
}

GtkAction *
thunar_gtk_ui_manager_get_action_by_name (GtkUIManager *ui_manager,
                                          const gchar  *action_name)
{
  GList     *groups;
  GtkAction *action = NULL;
  GList     *lp;

  groups = gtk_ui_manager_get_action_groups (ui_manager);
  for (lp = groups; lp != NULL && action == NULL; lp = lp->next)
    action = gtk_action_group_get_action (GTK_ACTION_GROUP (lp->data), action_name);

  return action;
}

/* ---------------- thunar-gio-extensions ---------------- */

GList *
thunar_g_file_list_new_from_string (const gchar *string)
{
  GList  *list = NULL;
  gchar **uris;
  gsize   n;

  uris = g_uri_list_extract_uris (string);
  for (n = 0; uris != NULL && uris[n] != NULL; ++n)
    list = g_list_append (list, g_file_new_for_uri (uris[n]));
  g_strfreev (uris);

  return list;
}

/* ---------------- thunar-util ---------------- */

static gchar *
br_util_strrchr_offset (const gchar *str,
                        gchar       *offset,
                        gchar        chr)
{
  gchar *p;
  for (p = offset; p >= str; --p)
    if (*p == chr)
      return p;
  return NULL;
}

gchar *
thunar_util_str_get_extension (const gchar *filename)
{
  static const gchar *compressed[] = { "gz", "bz2", "lzma", "lrz", "rpm", "lzo", "xz", "z" };
  gchar              *dot;
  gchar              *ext;
  guint               i;
  gchar              *dot2;
  gsize               len;
  gboolean            is_in;

  dot = strrchr (filename, '.');
  if (dot == NULL || dot == filename || dot[1] == '\0')
    return NULL;

  ext = dot + 1;

  for (i = 0; i < G_N_ELEMENTS (compressed); i++)
    {
      if (strcasecmp (ext, compressed[i]) == 0)
        {
          dot2 = br_util_strrchr_offset (filename, dot - 1, '.');
          if (dot2 != NULL && dot2 != filename)
            {
              len = dot - dot2 - 1;
              if (len >= 2 && len <= 5)
                dot = dot2;
            }
          return dot;
        }
    }

  if (strcasecmp (ext, "in") == 0)
    {
      for (i = 0, is_in = TRUE; is_in && i < 3; i++)
        {
          dot2 = br_util_strrchr_offset (filename, dot - 1, '.');
          len = dot - dot2 - 1;
          if (dot2 == NULL || dot2 == filename || len < 2)
            break;
          is_in = dot - dot2 == 3 && strncasecmp (dot2, ".in", 3) == 0;
          dot = dot2;
        }
    }

  return dot;
}

