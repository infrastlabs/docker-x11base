/* exo 兼容实现：手动 notify 同步替代 libexo 的 exo_binding 系列。
 *
 * 为什么不用 g_object_bind_property(_full)：静态 musl 构建下 transform 回调路径
 * 会在 GLib 内部断言处崩溃（2026-12-17 gdb 栈：on_source_notify →
 * g_value_get_boolean → type_check_is_value_type_U SIGSEGV）。改为自己连
 * notify::<prop> 手动取值/赋值，行为可控。
 *
 * 2026-12-19 修复关闭 bulk-rename 时大量 g_object_weak_unref / "no handler with id"
 * 告警：原实现持有 object2 强引用、却在 object1 的 weak notify 里对 object2 调
 * g_object_weak_unref(object2, br_binding_destroy, binding)（object2 从未注册过
 * 这个 weak ref）且清理顺序与对象销毁冲突。现照 libexo exo-binding.c 的语义：
 *   - 单向绑定：src 侧 notify handler 的 GClosureNotify 负责释放；dst 侧只挂 weak ref，
 *     dst 先销毁时由 weak notify 断开 src handler。
 *   - 双向绑定：两侧 notify handler 的 GClosureNotify 互相断开，二者都断开后释放。
 * 不再持有任何强引用，两个对象任意一个销毁都能干净解绑。
 */
#include <gtk/gtk.h>
#include <string.h>

#include "br-compat.h"

typedef struct
{
  GObject *object1;   /* 弱引用（不持强引用） */
  GObject *object2;   /* 弱引用（不持强引用） */
  gchar   *property1;
  gchar   *property2;
  gboolean negate;    /* TRUE: object2 = !object1 */
  gboolean mutual;    /* TRUE: 双向 */
  gulong   sid1;
  gulong   sid2;
  gint     pending;   /* 双向绑定：尚未断开的 handler 数 */
} BrBinding;

static void br_binding_free (BrBinding *binding);
static void br_binding_dst_destroyed (gpointer data, GObject *where_the_object_was);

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

  if (binding->object2 == NULL)
    return;
  if (binding->sid2 != 0)
    g_signal_handler_block (binding->object2, binding->sid2);

  br_binding_transfer (binding->object1, binding->property1,
                       binding->object2, binding->property2,
                       binding->negate);

  if (binding->sid2 != 0 && binding->object2 != NULL)
    g_signal_handler_unblock (binding->object2, binding->sid2);
}

static void
br_binding_notify2 (GObject    *object,
                    GParamSpec *pspec,
                    gpointer    user_data)
{
  BrBinding *binding = user_data;

  if (binding->object1 == NULL)
    return;
  if (binding->sid1 != 0)
    g_signal_handler_block (binding->object1, binding->sid1);

  br_binding_transfer (binding->object2, binding->property2,
                       binding->object1, binding->property1,
                       FALSE);

  if (binding->sid1 != 0 && binding->object1 != NULL)
    g_signal_handler_unblock (binding->object1, binding->sid1);
}

static void
br_binding_free (BrBinding *binding)
{
  g_free (binding->property1);
  g_free (binding->property2);
  g_free (binding);
}

/* ---- 单向绑定清理 ---- */

static void
br_direct_on_disconnect (gpointer  data,
                         GClosure *closure)
{
  BrBinding *binding = data;

  (void)closure;
  binding->sid1 = 0;
  if (binding->object2 != NULL)
    {
      GObject *object2 = binding->object2;
      binding->object2 = NULL;
      g_object_weak_unref (object2, br_binding_dst_destroyed, binding);
    }
  br_binding_free (binding);
}

static void
br_binding_dst_destroyed (gpointer  data,
                          GObject  *where_the_object_was)
{
  BrBinding *binding = data;

  (void)where_the_object_was;
  binding->object2 = NULL;
  if (binding->sid1 != 0)
    {
      GObject *object1 = binding->object1;
      gulong   sid1 = binding->sid1;
      binding->object1 = NULL;
      if (object1 != NULL)
        g_signal_handler_disconnect (object1, sid1); /* 触发 br_direct_on_disconnect 释放 */
      else
        br_binding_free (binding);
    }
  else
    {
      br_binding_free (binding);
    }
}

/* ---- 双向绑定清理 ---- */

static void
br_mutual_disconnect_side (BrBinding *binding,
                           gint       side)
{
  gulong   *self_sid;
  GObject  *other_obj;
  gulong   *other_sid;

  self_sid = (side == 1) ? &binding->sid1 : &binding->sid2;
  if (*self_sid == 0)
    return;
  *self_sid = 0;
  binding->pending--;

  if (binding->pending > 0)
    {
      other_obj = (side == 1) ? binding->object2 : binding->object1;
      other_sid = (side == 1) ? &binding->sid2 : &binding->sid1;
      if (other_obj != NULL && *other_sid != 0)
        {
          gulong sid = *other_sid;
          *other_sid = 0;
          binding->pending--;
          g_signal_handler_disconnect (other_obj, sid);
        }
    }

  if (binding->pending == 0)
    br_binding_free (binding);
}

static void
br_mutual_on_disconnect1 (gpointer  data,
                          GClosure *closure)
{
  (void)closure;
  br_mutual_disconnect_side (data, 1);
}

static void
br_mutual_on_disconnect2 (gpointer  data,
                          GClosure *closure)
{
  (void)closure;
  br_mutual_disconnect_side (data, 2);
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
  binding->object1   = object1;
  binding->object2   = object2;
  binding->property1 = g_strdup (property1);
  binding->property2 = g_strdup (property2);
  binding->negate    = negate;
  binding->mutual    = mutual;
  binding->pending   = mutual ? 2 : 1;

  signal_name = g_strdup_printf ("notify::%s", property1);
  binding->sid1 = g_signal_connect_data (object1, signal_name,
                                         G_CALLBACK (br_binding_notify1),
                                         binding,
                                         mutual ? br_mutual_on_disconnect1
                                                : br_direct_on_disconnect,
                                         0);
  g_free (signal_name);

  if (mutual)
    {
      signal_name = g_strdup_printf ("notify::%s", property2);
      binding->sid2 = g_signal_connect_data (object2, signal_name,
                                             G_CALLBACK (br_binding_notify2),
                                             binding,
                                             br_mutual_on_disconnect2,
                                             0);
      g_free (signal_name);
    }
  else
    {
      /* dst 侧只挂 weak ref，dst 先销毁时由 weak notify 断开 src handler */
      g_object_weak_ref (object2, br_binding_dst_destroyed, binding);
    }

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

/* standalone: 主窗口（bulk-rename 对话框）销毁时退出 gtk_main() */
void
br_standalone_dialog_destroyed (gpointer widget,
                                gpointer data)
{
  (void)widget;
  (void)data;
  gtk_main_quit ();
}
