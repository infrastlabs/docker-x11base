/* bulk-rename standalone 的 config.h（替代上游 configure 生成的 config.h）。
 * 只定义编译 renamer 套件所需的最小宏集合。 */
#ifndef BR_CONFIG_H
#define BR_CONFIG_H

#define GETTEXT_PACKAGE "Thunar"
#define PACKAGE_VERSION_STRING "1.6.18"
#define PACKAGE_LOCALE_DIR "/usr/local/static/bulk-rename/share/locale"
#define DATADIR "/usr/share"

#define HAVE_MEMORY_H 1
#define HAVE_STRING_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_TIME_H 1
#define HAVE_STRPTIME 1
#define HAVE_PCRE 1

/* libexif：启用（date renamer 的 "Date Picture Taken" 模式） */
#define HAVE_EXIF 1

#endif /* !BR_CONFIG_H */
