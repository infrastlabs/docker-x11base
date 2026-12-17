/* libxfce4ui shim：只提供 bulk-rename 用到的 XfceRc 配置 API + xfce_dialog_show_help。
 * XfceRc 用 GKeyFile 实现（写 ~/.config/<relpath>，组/键语义与 xfce4 一致）。 */
#ifndef BR_LIBXFCE4UI_SHIM_H
#define BR_LIBXFCE4UI_SHIM_H

#include <gtk/gtk.h>

G_BEGIN_DECLS

typedef enum
{
  XFCE_RESOURCE_DATA,
  XFCE_RESOURCE_CONFIG,
  XFCE_RESOURCE_CACHE,
  XFCE_RESOURCE_ICONS,
  XFCE_RESOURCE_THEMES,
} XfceResourceType;

typedef struct _BrXfceRc BrXfceRc;
typedef BrXfceRc XfceRc;

XfceRc  *xfce_rc_config_open            (XfceResourceType type,
                                         const gchar     *resource,
                                         gboolean         read_only);
void     xfce_rc_close                  (XfceRc          *rc);
void     xfce_rc_set_group              (XfceRc          *rc,
                                         const gchar     *group);
const gchar *xfce_rc_read_entry_untranslated (XfceRc     *rc,
                                              const gchar *key,
                                              const gchar *fallback);
gchar  **xfce_rc_get_entries            (XfceRc          *rc,
                                         const gchar     *group);
void     xfce_rc_write_entry            (XfceRc          *rc,
                                         const gchar     *key,
                                         const gchar     *value);
void     xfce_rc_delete_group           (XfceRc          *rc,
                                         const gchar     *group,
                                         gboolean         global);
void     xfce_dialog_show_help          (GtkWindow       *parent,
                                         const gchar     *component,
                                         const gchar     *page,
                                         const gchar     *offset);

G_END_DECLS

#endif /* !BR_LIBXFCE4UI_SHIM_H */
