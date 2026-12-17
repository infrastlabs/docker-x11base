/* ThunarFileMonitor 兼容实现：只提供 model 需要的 "file-changed"/"file-destroyed"
 * 两个信号与默认单例。standalone 场景不做真实文件监控（不触发）。 */
#ifndef BR_THUNAR_FILE_MONITOR_H
#define BR_THUNAR_FILE_MONITOR_H

#include <glib-object.h>

#include <thunar/thunar-file.h>

G_BEGIN_DECLS

typedef struct _ThunarFileMonitorClass ThunarFileMonitorClass;
typedef struct _ThunarFileMonitor      ThunarFileMonitor;

#define THUNAR_TYPE_FILE_MONITOR            (thunar_file_monitor_get_type ())
#define THUNAR_FILE_MONITOR(obj)            (G_TYPE_CHECK_INSTANCE_CAST ((obj), THUNAR_TYPE_FILE_MONITOR, ThunarFileMonitor))
#define THUNAR_IS_FILE_MONITOR(obj)         (G_TYPE_CHECK_INSTANCE_TYPE ((obj), THUNAR_TYPE_FILE_MONITOR))

GType              thunar_file_monitor_get_type  (void) G_GNUC_CONST;
ThunarFileMonitor *thunar_file_monitor_get_default (void);

G_END_DECLS

#endif /* !BR_THUNAR_FILE_MONITOR_H */
