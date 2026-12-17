/* ThunarFileMonitor 兼容实现：真实文件监控。
 *
 * 上游 thunar 用一个全局 monitor 跟踪所有存活的 ThunarFile 并转发
 * ::file-changed / ::file-destroyed。这里用 GFileMonitor 实现同等语义：
 *   - ThunarFile 创建时 br_file_monitor_watch_file() 注册
 *   - 文件被修改（CHANGES_DONE_HINT）→ 发 file-changed
 *   - 文件被删除/移走（DELETED / MOVED_OUT）→ 发 file-destroyed
 *   - ThunarFile 销毁时自动注销（g_object_weak_ref） */
#include <gtk/gtk.h>

#include "br-compat.h"
#include "thunar/thunar-file.h"
#include "thunar/thunar-file-monitor.h"

struct _ThunarFileMonitorClass
{
  GObjectClass __parent__;
};

struct _ThunarFileMonitor
{
  GObject __parent__;

  /* ThunarFile* → GFileMonitor* */
  GHashTable *monitors;
};

enum
{
  FILE_CHANGED,
  FILE_DESTROYED,
  LAST_SIGNAL
};

static guint             monitor_signals[LAST_SIGNAL];
static ThunarFileMonitor *file_monitor_default = NULL;

G_DEFINE_TYPE (ThunarFileMonitor, thunar_file_monitor, G_TYPE_OBJECT)



static void
br_monitor_file_changed (GFileMonitor      *monitor,
                         GFile             *gfile,
                         GFile             *other_file,
                         GFileMonitorEvent  event_type,
                         gpointer           user_data)
{
  ThunarFile *file = user_data;
  ThunarFileMonitor *self = thunar_file_monitor_get_default ();

  switch (event_type)
    {
    case G_FILE_MONITOR_EVENT_CHANGES_DONE_HINT:
    case G_FILE_MONITOR_EVENT_CHANGED:
    case G_FILE_MONITOR_EVENT_ATTRIBUTE_CHANGED:
      /* 先刷新缓存（display_name / mtime），model 的 file_changed 处理器
       * 会比对 date_changed 判断是否需要重算新名 */
      br_thunar_file_refresh (file);
      g_signal_emit (self, monitor_signals[FILE_CHANGED], 0, file);
      break;

    case G_FILE_MONITOR_EVENT_DELETED:
    case G_FILE_MONITOR_EVENT_MOVED_OUT:
    case G_FILE_MONITOR_EVENT_RENAMED:
      g_signal_emit (self, monitor_signals[FILE_DESTROYED], 0, file);
      break;

    default:
      break;
    }

  g_object_unref (self);
}

static void
br_monitor_file_unwatch (gpointer data,
                         GObject *where_the_object_was)
{
  ThunarFileMonitor *self = file_monitor_default;
  GFileMonitor      *monitor;

  if (self == NULL)
    return;

  monitor = g_hash_table_lookup (self->monitors, where_the_object_was);
  if (monitor != NULL)
    {
      g_signal_handlers_disconnect_by_func (monitor, br_monitor_file_changed, where_the_object_was);
      g_file_monitor_cancel (monitor);
      g_hash_table_remove (self->monitors, where_the_object_was);
    }
}

/* 由 br-thunar-file.c 在 ThunarFile 构造时调用 */
void
br_file_monitor_watch_file (struct _ThunarFile *file)
{
  ThunarFileMonitor *self;
  GFile             *gfile;
  GFileMonitor      *monitor;

  if (file == NULL)
    return;

  self = thunar_file_monitor_get_default ();
  if (self == NULL)
    return;

  if (g_hash_table_lookup (self->monitors, file) != NULL)
    {
      g_object_unref (self);
      return;
    }

  gfile = thunar_file_get_file (file);
  monitor = g_file_monitor_file (gfile, G_FILE_MONITOR_NONE, NULL, NULL);
  if (monitor != NULL)
    {
      g_signal_connect (monitor, "changed", G_CALLBACK (br_monitor_file_changed), file);
      g_hash_table_insert (self->monitors, file, monitor);
      g_object_weak_ref (G_OBJECT (file), br_monitor_file_unwatch, NULL);
    }

  g_object_unref (self);
}

static void
thunar_file_monitor_finalize (GObject *object)
{
  ThunarFileMonitor *self = THUNAR_FILE_MONITOR (object);

  if (self->monitors != NULL)
    {
      GHashTableIter iter;
      gpointer       key;
      gpointer       value;

      g_hash_table_iter_init (&iter, self->monitors);
      while (g_hash_table_iter_next (&iter, &key, &value))
        {
          g_signal_handlers_disconnect_by_func (value, br_monitor_file_changed, key);
          g_file_monitor_cancel (G_FILE_MONITOR (value));
          /* value 的 unref 由 hash 的 value_destroy_func 负责，勿重复 */
        }
      g_hash_table_destroy (self->monitors);
      self->monitors = NULL;
    }

  G_OBJECT_CLASS (thunar_file_monitor_parent_class)->finalize (object);
}

static void
thunar_file_monitor_class_init (ThunarFileMonitorClass *klass)
{
  G_OBJECT_CLASS (klass)->finalize = thunar_file_monitor_finalize;

  monitor_signals[FILE_CHANGED] =
    g_signal_new ("file-changed",
                  G_TYPE_FROM_CLASS (klass),
                  G_SIGNAL_NO_HOOKS,
                  0, NULL, NULL,
                  g_cclosure_marshal_VOID__OBJECT,
                  G_TYPE_NONE, 1, THUNAR_TYPE_FILE);

  monitor_signals[FILE_DESTROYED] =
    g_signal_new ("file-destroyed",
                  G_TYPE_FROM_CLASS (klass),
                  G_SIGNAL_NO_HOOKS,
                  0, NULL, NULL,
                  g_cclosure_marshal_VOID__OBJECT,
                  G_TYPE_NONE, 1, THUNAR_TYPE_FILE);
}

static void
thunar_file_monitor_init (ThunarFileMonitor *monitor)
{
  monitor->monitors = g_hash_table_new_full (g_direct_hash, g_direct_equal,
                                             NULL, g_object_unref);
}

ThunarFileMonitor *
thunar_file_monitor_get_default (void)
{
  if (G_UNLIKELY (file_monitor_default == NULL))
    {
      /* 自持一个引用：get_default() 的调用方会 unref 返回的引用，
       * 若不额外 ref，对象会在首个调用方 unref 时被销毁（监控随之失效）。 */
      file_monitor_default = g_object_new (THUNAR_TYPE_FILE_MONITOR, NULL);
      g_object_ref (file_monitor_default);
      g_object_add_weak_pointer (G_OBJECT (file_monitor_default),
                                 (gpointer) &file_monitor_default);
    }
  else
    {
      g_object_ref (G_OBJECT (file_monitor_default));
    }

  return file_monitor_default;
}
