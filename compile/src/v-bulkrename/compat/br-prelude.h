/* 全局前置头（编译时 -include）：给上游 thunar/sbr/thunarx 源码补上
 *  i18n 宏与 thunarx 私有宏，避免逐文件改 include。 */
#ifndef BR_PRELUDE_H
#define BR_PRELUDE_H

#include <glib/gi18n.h>

/* 上游 thunar 用 I_() 包静态字符串 */
#ifndef I_
#define I_(string) (g_intern_static_string ((string)))
#endif

#endif /* !BR_PRELUDE_H */
