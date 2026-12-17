/* ThunarFile 兼容实现（standalone 用）：GFile + GFileInfo 的轻量包装，
 * 同时实现 ThunarxFileInfo 接口（sbr renamer 通过它取 uri/file-info）。
 * 只提供 bulk-rename 需要的 API 子集，签名与 thunar 1.6.18 一致。 */
#ifndef BR_THUNAR_FILE_H
#define BR_THUNAR_FILE_H

#include <gio/gio.h>
#include <gtk/gtk.h>

#include <thunarx/thunarx.h>

G_BEGIN_DECLS

typedef struct _ThunarFileClass ThunarFileClass;
typedef struct _ThunarFile      ThunarFile;

#define THUNAR_TYPE_FILE            (thunar_file_get_type ())
#define THUNAR_FILE(obj)            (G_TYPE_CHECK_INSTANCE_CAST ((obj), THUNAR_TYPE_FILE, ThunarFile))
#define THUNAR_FILE_CLASS(klass)    (G_TYPE_CHECK_CLASS_CAST ((klass), THUNAR_TYPE_FILE, ThunarFileClass))
#define THUNAR_IS_FILE(obj)         (G_TYPE_CHECK_INSTANCE_TYPE ((obj), THUNAR_TYPE_FILE))
#define THUNAR_IS_FILE_CLASS(klass) (G_TYPE_CHECK_CLASS_TYPE ((klass), THUNAR_TYPE_FILE))
#define THUNAR_FILE_GET_CLASS(obj)  (G_TYPE_INSTANCE_GET_CLASS ((obj), THUNAR_TYPE_FILE, ThunarFileClass))

typedef enum
{
  THUNAR_FILE_DATE_ACCESSED,
  THUNAR_FILE_DATE_CHANGED,
  THUNAR_FILE_DATE_MODIFIED,
} ThunarFileDateType;

GType        thunar_file_get_type            (void) G_GNUC_CONST;

ThunarFile  *thunar_file_get                 (GFile            *file,
                                              GError          **error);
ThunarFile  *thunar_file_get_for_uri         (const gchar      *uri,
                                              GError          **error);
GFile       *thunar_file_get_file            (const ThunarFile *file) G_GNUC_PURE;
GFileInfo   *thunar_file_get_info            (const ThunarFile *file) G_GNUC_PURE;

const gchar *thunar_file_get_display_name    (const ThunarFile *file) G_GNUC_CONST;
gchar       *thunar_file_get_basename        (const ThunarFile *file) G_GNUC_MALLOC;
gchar       *thunar_file_get_content_type    (const ThunarFile *file) G_GNUC_MALLOC;
gchar       *thunar_file_get_uri             (const ThunarFile *file) G_GNUC_MALLOC;
gboolean     thunar_file_is_directory        (const ThunarFile *file) G_GNUC_PURE;
gboolean     thunar_file_is_symlink          (const ThunarFile *file) G_GNUC_PURE;

guint64      thunar_file_get_date            (const ThunarFile *file,
                                              ThunarFileDateType date_type) G_GNUC_PURE;

gboolean     thunar_file_rename              (ThunarFile       *file,
                                              const gchar      *name,
                                              GCancellable     *cancellable,
                                              gboolean          called_from_job,
                                              GError          **error);

gint         thunar_file_compare_by_name     (const ThunarFile *file_a,
                                              const ThunarFile *file_b,
                                              gboolean          case_sensitive) G_GNUC_PURE;

G_END_DECLS

#endif /* !BR_THUNAR_FILE_H */
