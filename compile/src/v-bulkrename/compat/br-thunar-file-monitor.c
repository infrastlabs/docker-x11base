/* ThunarFileMonitor 兼容实现：只提供 model 需要的两个信号 + 默认单例。
 * standalone 不做真实监控（不触发信号），语义上等价"没有外部变更"。 */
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
};

enum
{
  FILE_CHANGED,
  FILE_DESTROYED,
  LAST_SIGNAL
};

static guint           monitor_signals[LAST_SIGNAL];
static ThunarFileMonitor *file_monitor_default = NULL;

G_DEFINE_TYPE (ThunarFileMonitor, thunar_file_monitor, G_TYPE_OBJECT)



static void
thunar_file_monitor_class_init (ThunarFileMonitorClass *klass)
{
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
}

ThunarFileMonitor *
thunar_file_monitor_get_default (void)
{
  if (G_UNLIKELY (file_monitor_default == NULL))
    {
      file_monitor_default = g_object_new (THUNAR_TYPE_FILE_MONITOR, NULL);
      g_object_add_weak_pointer (G_OBJECT (file_monitor_default),
                                 (gpointer) &file_monitor_default);
    }
  else
    {
      g_object_ref (G_OBJECT (file_monitor_default));
    }

  return file_monitor_default;
}
