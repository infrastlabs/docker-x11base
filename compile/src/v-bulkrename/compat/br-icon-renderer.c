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



static void
thunar_icon_renderer_update_pixbuf (ThunarIconRenderer *renderer)
{
  GtkIconTheme *icon_theme;
  GdkPixbuf    *pixbuf = NULL;
  const gchar  *icon_name = "text-x-generic";

  if (renderer->file == NULL)
    {
      g_object_set (G_OBJECT (renderer), "pixbuf", NULL, NULL);
      return;
    }

  if (thunar_file_is_directory (renderer->file))
    icon_name = "folder";

  icon_theme = gtk_icon_theme_get_default ();
  pixbuf = gtk_icon_theme_load_icon (icon_theme, icon_name,
                                     renderer->size > 0 ? renderer->size : 16,
                                     GTK_ICON_LOOKUP_FORCE_SIZE, NULL);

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
