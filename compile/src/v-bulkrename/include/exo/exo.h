/* exo shim：替代 libexo 的绑定/字符串工具（bulk-rename standalone 用）。
 * 上游 1.6.18 的 renamer/sbr 只用到 exo_binding_new / exo_mutual_binding_new /
 * exo_binding_new_with_negation / exo_str_is_equal + EXO_PARAM_* 宏。 */
#ifndef BR_EXO_SHIM_H
#define BR_EXO_SHIM_H

#include <gtk/gtk.h>
#include <glib/gi18n.h>
#include <string.h>

G_BEGIN_DECLS

#define EXO_PARAM_READABLE  (G_PARAM_READABLE | G_PARAM_STATIC_STRINGS)
#define EXO_PARAM_READWRITE (G_PARAM_READWRITE | G_PARAM_STATIC_STRINGS)

/* 上游 thunar 源码常用 I_()（g_intern_static_string 包装） */
#define I_(string) (g_intern_static_string ((string)))

#define EXO_STR_IS_EQUAL(a, b) \
  (((a) == (b)) || ((a) != NULL && (b) != NULL && strcmp ((a), (b)) == 0))

gboolean  exo_str_is_equal                (gconstpointer a,
                                           gconstpointer b);
GObject  *exo_binding_new                 (GObject      *src_object,
                                           const gchar  *src_property,
                                           GObject      *dst_object,
                                           const gchar  *dst_property);
GObject  *exo_binding_new_with_negation   (GObject      *src_object,
                                           const gchar  *src_property,
                                           GObject      *dst_object,
                                           const gchar  *dst_property);
GObject  *exo_mutual_binding_new          (GObject      *object1,
                                           const gchar  *property1,
                                           GObject      *object2,
                                           const gchar  *property2);

G_END_DECLS

#endif /* !BR_EXO_SHIM_H */
