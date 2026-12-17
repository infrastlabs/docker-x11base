/* ThunarxProviderFactory 兼容实现：standalone 只有内置 sbr provider，
 * 不扫描 plugins/ 目录、不加载 .so。list_providers(RENAMER_PROVIDER) 返回
 * 一个 ThunarSbrProvider 实例（内部含 6 个 renamer）。 */
#include <gtk/gtk.h>

#include <thunarx/thunarx.h>
#include <thunar-sbr/thunar-sbr-provider.h>

#include "br-compat.h"

struct _ThunarxProviderFactoryClass
{
  GObjectClass __parent__;
};

struct _ThunarxProviderFactory
{
  GObject __parent__;
};

static ThunarxProviderFactory *provider_factory_default = NULL;

G_DEFINE_TYPE (ThunarxProviderFactory, thunarx_provider_factory, G_TYPE_OBJECT)



static void
thunarx_provider_factory_class_init (ThunarxProviderFactoryClass *klass)
{
}

static void
thunarx_provider_factory_init (ThunarxProviderFactory *factory)
{
}

ThunarxProviderFactory *
thunarx_provider_factory_get_default (void)
{
  if (G_UNLIKELY (provider_factory_default == NULL))
    {
      provider_factory_default = g_object_new (THUNARX_TYPE_PROVIDER_FACTORY, NULL);
      g_object_add_weak_pointer (G_OBJECT (provider_factory_default),
                                 (gpointer) &provider_factory_default);
    }
  else
    {
      g_object_ref (G_OBJECT (provider_factory_default));
    }

  return provider_factory_default;
}

GList *
thunarx_provider_factory_list_providers (ThunarxProviderFactory *factory,
                                         GType                   type)
{
  GList *providers = NULL;

  g_return_val_if_fail (THUNARX_IS_PROVIDER_FACTORY (factory), NULL);

  /* standalone：只有内置 sbr provider */
  if (g_type_is_a (THUNAR_SBR_TYPE_PROVIDER, type))
    providers = g_list_prepend (providers, g_object_new (THUNAR_SBR_TYPE_PROVIDER, NULL));

  return providers;
}
