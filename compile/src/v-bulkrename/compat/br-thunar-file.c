/* ThunarFile 兼容实现：GFile + GFileInfo 轻量包装，并实现 ThunarxFileInfo 接口
 * （sbr renamer 通过该接口取 uri / file-info）。只覆盖 bulk-rename 需要的子集，
 * 语义对齐上游 thunar 1.6.18（display_name 稳定、date 取 GFileInfo 时间戳）。 */
#include <gtk/gtk.h>
#include <string.h>

#include <thunarx/thunarx.h>

#include "br-compat.h"
#include "thunar/thunar-file.h"
#include "thunar/thunar-file-monitor.h"

struct _ThunarFileClass
{
  GObjectClass __parent__;
};

struct _ThunarFile
{
  GObject  __parent__;

  GFile     *gfile;
  GFileInfo *info;
  gchar     *display_name;
  gchar     *collate_key;
  gchar     *collate_key_nocase;
};

static void thunar_file_file_info_iface_init (ThunarxFileInfoIface *iface);

G_DEFINE_TYPE_WITH_CODE (ThunarFile, thunar_file, G_TYPE_OBJECT,
                         G_IMPLEMENT_INTERFACE (THUNARX_TYPE_FILE_INFO,
                                                thunar_file_file_info_iface_init))



/* ---------------- ThunarxFileInfo 接口实现 ---------------- */

static gchar *
br_file_info_get_name (ThunarxFileInfo *file_info)
{
  return g_strdup (thunar_file_get_display_name (THUNAR_FILE (file_info)));
}

static gchar *
br_file_info_get_uri (ThunarxFileInfo *file_info)
{
  return g_file_get_uri (THUNAR_FILE (file_info)->gfile);
}

static gchar *
br_file_info_get_parent_uri (ThunarxFileInfo *file_info)
{
  GFile *parent = g_file_get_parent (THUNAR_FILE (file_info)->gfile);
  gchar *uri = parent != NULL ? g_file_get_uri (parent) : NULL;
  if (parent != NULL)
    g_object_unref (parent);
  return uri;
}

static gchar *
br_file_info_get_uri_scheme (ThunarxFileInfo *file_info)
{
  return g_file_get_uri_scheme (THUNAR_FILE (file_info)->gfile);
}

static gchar *
br_file_info_get_mime_type (ThunarxFileInfo *file_info)
{
  ThunarFile *file = THUNAR_FILE (file_info);
  return file->info != NULL ? g_strdup (g_file_info_get_content_type (file->info)) : NULL;
}

static gboolean
br_file_info_has_mime_type (ThunarxFileInfo *file_info,
                            const gchar     *mime_type)
{
  gchar    *content_type;
  gboolean  result;

  content_type = br_file_info_get_mime_type (file_info);
  if (content_type == NULL)
    return FALSE;

  result = g_content_type_is_a (content_type, mime_type);
  g_free (content_type);
  return result;
}

static gboolean
br_file_info_is_directory (ThunarxFileInfo *file_info)
{
  return thunar_file_is_directory (THUNAR_FILE (file_info));
}

static GFileInfo *
br_file_info_get_file_info (ThunarxFileInfo *file_info)
{
  ThunarFile *file = THUNAR_FILE (file_info);
  if (file->info == NULL)
    return NULL;
  return g_file_info_dup (file->info);
}

static GFileInfo *
br_file_info_get_filesystem_info (ThunarxFileInfo *file_info)
{
  ThunarFile *file = THUNAR_FILE (file_info);
  return g_file_query_filesystem_info (file->gfile, THUNARX_FILESYSTEM_INFO_NAMESPACE, NULL, NULL);
}

static GFile *
br_file_info_get_location (ThunarxFileInfo *file_info)
{
  return g_object_ref (THUNAR_FILE (file_info)->gfile);
}

static void
thunar_file_file_info_iface_init (ThunarxFileInfoIface *iface)
{
  iface->get_name            = br_file_info_get_name;
  iface->get_uri             = br_file_info_get_uri;
  iface->get_parent_uri      = br_file_info_get_parent_uri;
  iface->get_uri_scheme      = br_file_info_get_uri_scheme;
  iface->get_mime_type       = br_file_info_get_mime_type;
  iface->has_mime_type       = br_file_info_has_mime_type;
  iface->is_directory        = br_file_info_is_directory;
  iface->get_file_info       = br_file_info_get_file_info;
  iface->get_filesystem_info = br_file_info_get_filesystem_info;
  iface->get_location        = br_file_info_get_location;
}



/* ---------------- GObject ---------------- */

static void
thunar_file_finalize (GObject *object)
{
  ThunarFile *file = THUNAR_FILE (object);

  g_free (file->display_name);
  g_free (file->collate_key);
  g_free (file->collate_key_nocase);
  g_object_unref (file->gfile);
  if (file->info != NULL)
    g_object_unref (file->info);

  G_OBJECT_CLASS (thunar_file_parent_class)->finalize (object);
}

static void
thunar_file_class_init (ThunarFileClass *klass)
{
  G_OBJECT_CLASS (klass)->finalize = thunar_file_finalize;
}

static void
thunar_file_init (ThunarFile *file)
{
}



/* ---------------- API ---------------- */

static ThunarFile *
br_thunar_file_new (GFile     *gfile,
                    GFileInfo *info)
{
  ThunarFile *file;

  file = g_object_new (THUNAR_TYPE_FILE, NULL);
  file->gfile = g_object_ref (gfile);
  file->info  = info != NULL ? g_object_ref (info) : NULL;

  file->display_name = info != NULL
                     ? g_strdup (g_file_info_get_display_name (info))
                     : g_file_get_basename (gfile);
  if (file->display_name == NULL)
    file->display_name = g_file_get_path (gfile);

  if (file->display_name != NULL)
    {
      file->collate_key        = g_utf8_collate_key (file->display_name, -1);
      file->collate_key_nocase = g_utf8_collate_key_for_filename (file->display_name, -1);
    }

  /* 注册到文件监控（外部改动 → ::file-changed，删除 → ::file-destroyed） */
  if (g_getenv ("BR_NO_WATCH") == NULL)
    br_file_monitor_watch_file (file);

  return file;
}

ThunarFile *
thunar_file_get (GFile   *gfile,
                 GError **error)
{
  GFileInfo  *info;
  ThunarFile *file;

  g_return_val_if_fail (G_IS_FILE (gfile), NULL);

  info = g_file_query_info (gfile,
                            "standard::*,time::*,access::*,unix::*,id::filesystem",
                            G_FILE_QUERY_INFO_NONE, NULL, error);
  if (info == NULL)
    return NULL;

  file = br_thunar_file_new (gfile, info);
  g_object_unref (info);
  return file;
}

ThunarFile *
thunar_file_get_for_uri (const gchar *uri,
                         GError     **error)
{
  GFile      *gfile;
  ThunarFile *file;

  g_return_val_if_fail (uri != NULL && *uri != '\0', NULL);

  gfile = g_file_new_for_uri (uri);
  file = thunar_file_get (gfile, error);
  g_object_unref (gfile);
  return file;
}

GFile *
thunar_file_get_file (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return file->gfile;
}

GFileInfo *
thunar_file_get_info (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return file->info;
}

const gchar *
thunar_file_get_display_name (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return file->display_name;
}

gchar *
thunar_file_get_basename (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return g_file_get_basename (file->gfile);
}

gchar *
thunar_file_get_content_type (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return file->info != NULL ? g_strdup (g_file_info_get_content_type (file->info)) : NULL;
}

gchar *
thunar_file_get_uri (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), NULL);
  return g_file_get_uri (file->gfile);
}

gboolean
thunar_file_is_directory (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), FALSE);
  if (file->info != NULL)
    return g_file_info_get_file_type (file->info) == G_FILE_TYPE_DIRECTORY;
  return FALSE;
}

gboolean
thunar_file_is_symlink (const ThunarFile *file)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), FALSE);
  if (file->info != NULL)
    return g_file_info_get_is_symlink (file->info);
  return FALSE;
}

guint64
thunar_file_get_date (const ThunarFile   *file,
                      ThunarFileDateType  date_type)
{
  g_return_val_if_fail (THUNAR_IS_FILE (file), 0);

  if (file->info == NULL)
    return 0;

  switch (date_type)
    {
    case THUNAR_FILE_DATE_ACCESSED:
      return g_file_info_get_attribute_uint64 (file->info, G_FILE_ATTRIBUTE_TIME_ACCESS);
    case THUNAR_FILE_DATE_CHANGED:
      return g_file_info_get_attribute_uint64 (file->info, G_FILE_ATTRIBUTE_TIME_CHANGED);
    case THUNAR_FILE_DATE_MODIFIED:
    default:
      return g_file_info_get_attribute_uint64 (file->info, G_FILE_ATTRIBUTE_TIME_MODIFIED);
    }
}

/* 重命名：GFile set_display_name（desktop 特殊处理略，standalone 场景不需要） */
gboolean
thunar_file_rename (ThunarFile   *file,
                    const gchar  *name,
                    GCancellable *cancellable,
                    gboolean      called_from_job,
                    GError      **error)
{
  GFile     *renamed;
  GFileInfo *info;

  g_return_val_if_fail (THUNAR_IS_FILE (file), FALSE);
  g_return_val_if_fail (g_utf8_validate (name, -1, NULL), FALSE);

  renamed = g_file_set_display_name (file->gfile, name, cancellable, error);
  if (renamed == NULL)
    return FALSE;

  /* 更新缓存：新 gfile + 重新查询 info/display_name */
  info = g_file_query_info (renamed,
                            "standard::*,time::*,access::*,unix::*,id::filesystem",
                            G_FILE_QUERY_INFO_NONE, cancellable, NULL);

  g_object_unref (file->gfile);
  file->gfile = renamed;

  if (file->info != NULL)
    g_object_unref (file->info);
  file->info = info;

  g_free (file->display_name);
  g_free (file->collate_key);
  g_free (file->collate_key_nocase);

  file->display_name = info != NULL
                     ? g_strdup (g_file_info_get_display_name (info))
                     : g_file_get_basename (renamed);
  file->collate_key        = file->display_name != NULL ? g_utf8_collate_key (file->display_name, -1) : NULL;
  file->collate_key_nocase = file->display_name != NULL ? g_utf8_collate_key_for_filename (file->display_name, -1) : NULL;

  return TRUE;
}

/* 刷新缓存信息（外部修改后由 file monitor 调用） */
void
br_thunar_file_refresh (ThunarFile *file)
{
  GFileInfo *info;

  g_return_if_fail (THUNAR_IS_FILE (file));

  info = g_file_query_info (file->gfile,
                            "standard::*,time::*,access::*,unix::*,id::filesystem",
                            G_FILE_QUERY_INFO_NONE, NULL, NULL);
  if (info == NULL)
    return;

  if (file->info != NULL)
    g_object_unref (file->info);
  file->info = info;

  g_free (file->display_name);
  g_free (file->collate_key);
  g_free (file->collate_key_nocase);

  file->display_name = g_strdup (g_file_info_get_display_name (info));
  if (file->display_name != NULL)
    {
      file->collate_key        = g_utf8_collate_key (file->display_name, -1);
      file->collate_key_nocase = g_utf8_collate_key_for_filename (file->display_name, -1);
    }
}

gint
thunar_file_compare_by_name (const ThunarFile *file_a,
                             const ThunarFile *file_b,
                             gboolean          case_sensitive)
{
  gint result = 0;

  if (file_a->info == NULL || file_b->info == NULL)
    return g_strcmp0 (file_a->display_name, file_b->display_name);

  if (!case_sensitive)
    result = g_strcmp0 (file_a->collate_key_nocase, file_b->collate_key_nocase);

  if (result == 0)
    result = g_strcmp0 (file_a->collate_key, file_b->collate_key);

  return result;
}
