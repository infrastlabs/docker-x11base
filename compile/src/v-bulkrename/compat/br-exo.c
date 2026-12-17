/* exo 兼容实现：手动 notify 同步替代 libexo 的 exo_binding 系列。
 *
 * 为什么不用 g_object_bind_property(_full)：静态 musl 构建下 transform 回调路径
 * 会在 GLib 内部断言处崩溃（2026-12-17 gdb 栈：on_source_notify →
 * g_value_get_boolean → type_check_is_value_type_U SIGSEGV）。改为自己连
 * notify::<prop> 手动取值/赋值，行为可控。 */
#include <gtk/gtk.h>
#include <string.h>

#include "br-compat.h"

typedef struct
{
  GObject *object1;
  GObject *object2;
  gchar   *property1;
  gchar   *property2;
  gboolean negate;   /* TRUE: object2 = !object1 */
  gboolean mutual;   /* TRUE: 双向 */
  gulong   sid1;
  gulong   sid2;
} BrBinding;

/* 把 src 的属性值写到 dst（必要时做类型转换；negate 仅用于布尔） */
static void
br_binding_transfer (GObject     *src,
                     const gchar *src_property,
                     GObject     *dst,
                     const gchar *dst_property,
                     gboolean     negate)
{
  GValue      src_value = { 0, };
  GValue      dst_value = { 0, };
  GParamSpec *src_pspec;
  GParamSpec *dst_pspec;

  src_pspec = g_object_class_find_property (G_OBJECT_GET_CLASS (src), src_property);
  dst_pspec = g_object_class_find_property (G_OBJECT_GET_CLASS (dst), dst_property);
  if (src_pspec == NULL || dst_pspec == NULL)
    return;

  g_value_init (&src_value, G_PARAM_SPEC_VALUE_TYPE (src_pspec));
  g_object_get_property (src, src_property, &src_value);

  g_value_init (&dst_value, G_PARAM_SPEC_VALUE_TYPE (dst_pspec));

  if (negate && G_VALUE_HOLDS_BOOLEAN (&src_value) && G_VALUE_HOLDS_BOOLEAN (&dst_value))
    {
      g_value_set_boolean (&dst_value, !g_value_get_boolean (&src_value));
    }
  else if (G_VALUE_TYPE (&src_value) == G_VALUE_TYPE (&dst_value))
    {
      g_value_copy (&src_value, &dst_value);
    }
  else if (!g_value_transform (&src_value, &dst_value))
    {
      /* 兜底：enum ↔ int */
      if (G_VALUE_HOLDS_ENUM (&src_value) && G_VALUE_HOLDS_INT (&dst_value))
        g_value_set_int (&dst_value, g_value_get_enum (&src_value));
      else if (G_VALUE_HOLDS_INT (&src_value) && G_VALUE_HOLDS_ENUM (&dst_value))
        g_value_set_enum (&dst_value, g_value_get_int (&src_value));
    }

  g_object_set_property (dst, dst_property, &dst_value);

  g_value_unset (&src_value);
  g_value_unset (&dst_value);
}

static void
br_binding_notify1 (GObject    *object,
                    GParamSpec *pspec,
                    gpointer    user_data)
{
  BrBinding *binding = user_data;

  if (binding->sid2 != 0)
    g_signal_handler_block (binding->object2, binding->sid2);

  br_binding_transfer (binding->object1, binding->property1,
                       binding->object2, binding->property2,
                       binding->negate);

  if (binding->sid2 != 0)
    g_signal_handler_unblock (binding->object2, binding->sid2);
}

static void
br_binding_notify2 (GObject    *object,
                    GParamSpec *pspec,
                    gpointer    user_data)
{
  BrBinding *binding = user_data;

  if (binding->sid1 != 0)
    g_signal_handler_block (binding->object1, binding->sid1);

  br_binding_transfer (binding->object2, binding->property2,
                       binding->object1, binding->property1,
                       FALSE);

  if (binding->sid1 != 0)
    g_signal_handler_unblock (binding->object1, binding->sid1);
}

/* 绑定随两端对象销毁自动断开（GObject 销毁时会断开该对象上的所有 signal），
 * 这里只需在 object1 销毁时释放 BrBinding 本体。 */
static void
br_binding_destroy (gpointer data,
                    GObject  *where_the_object_was)
{
  BrBinding *binding = data;

  if (binding->sid2 != 0)
    g_signal_handler_disconnect (binding->object2, binding->sid2);

  g_object_weak_unref (G_OBJECT (binding->object2), br_binding_destroy, binding);
  g_object_unref (binding->object2);
  g_free (binding->property1);
  g_free (binding->property2);
  g_free (binding);
}

static GObject *
br_binding_new (GObject     *object1,
                const gchar *property1,
                GObject     *object2,
                const gchar *property2,
                gboolean     negate,
                gboolean     mutual)
{
  BrBinding *binding;
  gchar     *signal_name;

  g_return_val_if_fail (G_IS_OBJECT (object1), NULL);
  g_return_val_if_fail (G_IS_OBJECT (object2), NULL);
  g_return_val_if_fail (property1 != NULL && property2 != NULL, NULL);

  binding = g_new0 (BrBinding, 1);
  binding->object1   = object1;   /* 弱引用（由 weak_unref 管理） */
  binding->object2   = g_object_ref (object2);
  binding->property1 = g_strdup (property1);
  binding->property2 = g_strdup (property2);
  binding->negate    = negate;
  binding->mutual    = mutual;

  signal_name = g_strdup_printf ("notify::%s", property1);
  binding->sid1 = g_signal_connect_data (object1, signal_name,
                                         G_CALLBACK (br_binding_notify1),
                                         binding, NULL, 0);
  g_free (signal_name);

  if (mutual)
    {
      signal_name = g_strdup_printf ("notify::%s", property2);
      binding->sid2 = g_signal_connect_data (object2, signal_name,
                                             G_CALLBACK (br_binding_notify2),
                                             binding, NULL, 0);
      g_free (signal_name);
    }

  g_object_weak_ref (G_OBJECT (object1), br_binding_destroy, binding);

  /* 初始同步（object1 → object2） */
  br_binding_transfer (object1, property1, object2, property2, negate);

  /* 上游调用方只用 GObject* 承接返回值，不需要额外行为 */
  return G_OBJECT (g_object_new (G_TYPE_OBJECT, NULL));
}

gboolean
exo_str_is_equal (gconstpointer a,
                  gconstpointer b)
{
  if (a == b)
    return TRUE;
  if (a == NULL || b == NULL)
    return FALSE;
  return strcmp ((const gchar *) a, (const gchar *) b) == 0;
}

GObject *
exo_binding_new (GObject     *src_object,
                 const gchar *src_property,
                 GObject     *dst_object,
                 const gchar *dst_property)
{
  return br_binding_new (src_object, src_property, dst_object, dst_property, FALSE, FALSE);
}

GObject *
exo_binding_new_with_negation (GObject     *src_object,
                               const gchar *src_property,
                               GObject     *dst_object,
                               const gchar *dst_property)
{
  return br_binding_new (src_object, src_property, dst_object, dst_property, TRUE, FALSE);
}

GObject *
exo_mutual_binding_new (GObject     *object1,
                        const gchar *property1,
                        GObject     *object2,
                        const gchar *property2)
{
  return br_binding_new (object1, property1, object2, property2, FALSE, TRUE);
}
