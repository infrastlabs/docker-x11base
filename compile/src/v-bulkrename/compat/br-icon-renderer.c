/* ThunarIconRenderer 兼容实现：GtkCellRendererPixbuf 子类，按 "file"（ThunarFile）
 * 属性渲染文件图标（替代 thunar 的缩略图/emblems 逻辑；standalone 只需文件图标）。 */
#include <gtk/gtk.h>

#include "br-compat.h"
#include "thunar/thunar-file.h"

struct _ThunarIconRendererClass
{
  GtkCellRendererPixbufClass __parent__;
};

struct _ThunarIconRenderer
{
  GtkCellRendererPixbuf __parent__;

  ThunarFile *file;
  gint        size;
};

enum
{
  PROP_0,
  PROP_FILE,
  PROP_SIZE
};

G_DEFINE_TYPE (ThunarIconRenderer, thunar_icon_renderer, GTK_TYPE_CELL_RENDERER_PIXBUF)



/* 按文件类型（目录 / mime content-type）取主题图标名。
 * 用 g_content_type_get_icon() 拿 GIcon（含 symbolic/继承名），
 * 再走 gtk_icon_theme_lookup_by_gicon 解析，缺图时退回 generic。 */
static GdkPixbuf *
br_icon_for_file (ThunarFile *file,
                  gint        size)
{
  GtkIconTheme *icon_theme = gtk_icon_theme_get_default ();
  GIcon        *icon = NULL;
  GtkIconInfo  *info = NULL;
  GdkPixbuf    *pixbuf = NULL;
  gint          px = size > 0 ? size : 16;

  if (thunar_file_is_directory (file))
    {
      icon = g_themed_icon_new ("folder");
    }
  else
    {
      gchar *content_type = thunar_file_get_content_type (file);

      if (content_type != NULL)
        icon = g_content_type_get_icon (content_type);
      g_free (content_type);

      if (icon == NULL)
        icon = g_themed_icon_new ("text-x-generic");
    }

  info = gtk_icon_theme_lookup_by_gicon (icon_theme, icon, px,
                                         GTK_ICON_LOOKUP_FORCE_SIZE);
  if (info != NULL)
    {
      pixbuf = gtk_icon_info_load_icon (info, NULL);
      gtk_icon_info_free (info);
    }

  if (pixbuf == NULL)
    pixbuf = gtk_icon_theme_load_icon (icon_theme,
                                       thunar_file_is_directory (file) ? "folder" : "text-x-generic",
                                       px, GTK_ICON_LOOKUP_FORCE_SIZE, NULL);

  g_object_unref (icon);
  return pixbuf;
}

static void
thunar_icon_renderer_update_pixbuf (ThunarIconRenderer *renderer)
{
  GdkPixbuf *pixbuf;

  if (renderer->file == NULL)
    {
      g_object_set (G_OBJECT (renderer), "pixbuf", NULL, NULL);
      return;
    }

  pixbuf = br_icon_for_file (renderer->file, renderer->size);
  g_object_set (G_OBJECT (renderer), "pixbuf", pixbuf, NULL);
  if (pixbuf != NULL)
    g_object_unref (pixbuf);
}

static void
thunar_icon_renderer_get_property (GObject    *object,
                                   guint       prop_id,
                                   GValue     *value,
                                   GParamSpec *pspec)
{
  ThunarIconRenderer *renderer = THUNAR_ICON_RENDERER (object);

  switch (prop_id)
    {
    case PROP_FILE:
      g_value_set_object (value, renderer->file);
      break;
    case PROP_SIZE:
      g_value_set_int (value, renderer->size);
      break;
    default:
      G_OBJECT_WARN_INVALID_PROPERTY_ID (object, prop_id, pspec);
      break;
    }
}

static void
thunar_icon_renderer_set_property (GObject      *object,
                                   guint         prop_id,
                                   const GValue *value,
                                   GParamSpec   *pspec)
{
  ThunarIconRenderer *renderer = THUNAR_ICON_RENDERER (object);

  switch (prop_id)
    {
    case PROP_FILE:
      if (renderer->file != NULL)
        g_object_unref (renderer->file);
      renderer->file = g_value_get_object (value);
      if (renderer->file != NULL)
        g_object_ref (renderer->file);
      thunar_icon_renderer_update_pixbuf (renderer);
      break;
    case PROP_SIZE:
      renderer->size = g_value_get_int (value);
      thunar_icon_renderer_update_pixbuf (renderer);
      break;
    default:
      G_OBJECT_WARN_INVALID_PROPERTY_ID (object, prop_id, pspec);
      break;
    }
}

static void
thunar_icon_renderer_finalize (GObject *object)
{
  ThunarIconRenderer *renderer = THUNAR_ICON_RENDERER (object);

  if (renderer->file != NULL)
    g_object_unref (renderer->file);

  G_OBJECT_CLASS (thunar_icon_renderer_parent_class)->finalize (object);
}

static void
thunar_icon_renderer_class_init (ThunarIconRendererClass *klass)
{
  GObjectClass *gobject_class = G_OBJECT_CLASS (klass);

  gobject_class->get_property = thunar_icon_renderer_get_property;
  gobject_class->set_property = thunar_icon_renderer_set_property;
  gobject_class->finalize     = thunar_icon_renderer_finalize;

  g_object_class_install_property (gobject_class,
                                   PROP_FILE,
                                   g_param_spec_object ("file", "file", "file",
                                                        THUNAR_TYPE_FILE,
                                                        G_PARAM_READWRITE));

  g_object_class_install_property (gobject_class,
                                   PROP_SIZE,
                                   g_param_spec_int ("size", "size", "size",
                                                     0, 1024, 16,
                                                     G_PARAM_READWRITE));
}

static void
thunar_icon_renderer_init (ThunarIconRenderer *renderer)
{
  renderer->file = NULL;
  renderer->size = 16;
}
