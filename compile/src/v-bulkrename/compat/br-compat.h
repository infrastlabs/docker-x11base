/* br-compat.h —— bulk-rename standalone 的兼容层声明。
 *
 * 背景：上游 thunar 1.6.18 的 renamer 套件依赖 thunar 主程序内部对象
 * （ThunarFile/ThunarFileMonitor/ThunarIconRenderer/ThunarLauncher…）与
 * exo/libxfce4ui 若干工具函数。standalone 版不复用 thunar 主程序，故在
 * compat/ 下给出等价最小实现（签名与上游一致），上游 renamer/sbr 源码不改。
 */
#ifndef BR_COMPAT_H
#define BR_COMPAT_H

#include <gio/gio.h>
#include <gtk/gtk.h>

G_BEGIN_DECLS

/* ---------- thunar-icon-renderer ---------- */
typedef struct _ThunarIconRendererClass ThunarIconRendererClass;
typedef struct _ThunarIconRenderer      ThunarIconRenderer;

#define THUNAR_TYPE_ICON_RENDERER            (thunar_icon_renderer_get_type ())
#define THUNAR_ICON_RENDERER(obj)            (G_TYPE_CHECK_INSTANCE_CAST ((obj), THUNAR_TYPE_ICON_RENDERER, ThunarIconRenderer))

/* ThunarIconSize 由 include/thunar/thunar-enum-types.h 提供（避免重复定义） */
GType thunar_icon_renderer_get_type (void) G_GNUC_CONST;

/* ---------- exo 兼容（include/exo/exo.h 里也有声明，二者等价） ---------- */
gboolean  exo_str_is_equal              (gconstpointer a,
                                         gconstpointer b);
GObject  *exo_binding_new               (GObject      *src_object,
                                         const gchar  *src_property,
                                         GObject      *dst_object,
                                         const gchar  *dst_property);
GObject  *exo_binding_new_with_negation (GObject      *src_object,
                                         const gchar  *src_property,
                                         GObject      *dst_object,
                                         const gchar  *dst_property);
GObject  *exo_mutual_binding_new        (GObject      *object1,
                                         const gchar  *property1,
                                         GObject      *object2,
                                         const gchar  *property2);

/* ---------- XfceRc（GKeyFile 实现） ---------- */
typedef struct _BrXfceRc BrXfceRc;
/* 上游 dialog 源码用 XfceRc* 类型名 */
typedef BrXfceRc XfceRc;

typedef enum
{
  XFCE_RESOURCE_DATA,
  XFCE_RESOURCE_CONFIG,
  XFCE_RESOURCE_CACHE,
  XFCE_RESOURCE_ICONS,
  XFCE_RESOURCE_THEMES,
} XfceResourceType;

BrXfceRc    *xfce_rc_config_open               (XfceResourceType type,
                                                const gchar     *resource,
                                                gboolean         read_only);
void         xfce_rc_close                     (BrXfceRc        *rc);
void         xfce_rc_set_group                 (BrXfceRc        *rc,
                                                const gchar     *group);
const gchar *xfce_rc_read_entry_untranslated   (BrXfceRc        *rc,
                                                const gchar     *key,
                                                const gchar     *fallback);
gchar      **xfce_rc_get_entries               (BrXfceRc        *rc,
                                                const gchar     *group);
void         xfce_rc_write_entry               (BrXfceRc        *rc,
                                                const gchar     *key,
                                                const gchar     *value);
void         xfce_rc_delete_group              (BrXfceRc        *rc,
                                                const gchar     *group,
                                                gboolean         global);
void         xfce_dialog_show_help             (GtkWindow       *parent,
                                                const gchar     *component,
                                                const gchar     *page,
                                                const gchar     *offset);

/* ---------- thunar-dialogs ---------- */
void thunar_dialogs_show_about (GtkWindow   *parent,
                                const gchar *title,
                                const gchar *format,
                                ...) G_GNUC_PRINTF (3, 4);
void thunar_dialogs_show_error (gpointer     parent,
                                const GError *error,
                                const gchar *format,
                                ...) G_GNUC_PRINTF (3, 4);

/* ---------- thunar-gtk-extensions ---------- */
void       thunar_gtk_menu_run                  (GtkMenu            *menu,
                                                 gpointer            parent,
                                                 GtkMenuPositionFunc func,
                                                 gpointer            data,
                                                 guint               button,
                                                 guint32             activate_time);
GtkAction *thunar_gtk_ui_manager_get_action_by_name (GtkUIManager   *ui_manager,
                                                     const gchar    *action_name);

/* ---------- thunar-gio-extensions ---------- */
GList *thunar_g_file_list_new_from_string (const gchar *string);

/* ---------- thunar-file-monitor（真实监控） ---------- */
struct _ThunarFile;
void br_file_monitor_watch_file (struct _ThunarFile *file);
void br_thunar_file_refresh     (struct _ThunarFile *file);

/* ---------- thunar-util ---------- */
gchar *thunar_util_str_get_extension (const gchar *name) G_GNUC_WARN_UNUSED_RESULT;

G_END_DECLS

#endif /* !BR_COMPAT_H */
