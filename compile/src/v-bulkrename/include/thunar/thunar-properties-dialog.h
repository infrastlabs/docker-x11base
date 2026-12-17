/* shim：standalone 属性框（compat/br-properties-dialog.c 实现）。
 * 上游是 ThunarPropertiesDialog 类；这里退化为 GtkWidget（typedef 同名），
 * renamer dialog 源码零改动。 */
#ifndef __THUNAR_PROPERTIES_DIALOG_H__
#define __THUNAR_PROPERTIES_DIALOG_H__

#include <gtk/gtk.h>

G_BEGIN_DECLS;

typedef GtkWidget ThunarPropertiesDialog;

#define THUNAR_PROPERTIES_DIALOG(obj)    ((ThunarPropertiesDialog *) (obj))
#define THUNAR_IS_PROPERTIES_DIALOG(obj) (GTK_IS_WIDGET (obj))

GtkWidget *thunar_properties_dialog_new       (GtkWindow *parent);
void       thunar_properties_dialog_set_files (ThunarPropertiesDialog *dialog,
                                               GList                  *files);

G_END_DECLS

#endif /* !__THUNAR_PROPERTIES_DIALOG_H__ */
