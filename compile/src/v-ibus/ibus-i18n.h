/* ibus-i18n.h — 标准 gettext 封装（共用 domain "ibus" + 同一份 share/locale/<lang>/LC_MESSAGES/ibus.mo）
 * 面板与 ibus-setup 均调用 ibus_i18n_init() 后使用 _()；译文由 zh_CN.po 经 msgfmt 生成 ibus.mo。
 * 源串为英文（en_US 无需 .mo，找不到翻译回退原文）。 */
#ifndef IBUS_I18N_H
#define IBUS_I18N_H
#include <libintl.h>
#include <locale.h>

#ifndef GETTEXT_PACKAGE
#define GETTEXT_PACKAGE "ibus"
#endif
#ifndef IBUS_LOCALEDIR
#define IBUS_LOCALEDIR "/usr/local/static/ibus/share/locale"
#endif

static inline void
ibus_i18n_init (void)
{
    setlocale (LC_ALL, "");
    bindtextdomain (GETTEXT_PACKAGE, IBUS_LOCALEDIR);
    bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
    textdomain (GETTEXT_PACKAGE);
}

#define _(String) gettext (String)
#endif
