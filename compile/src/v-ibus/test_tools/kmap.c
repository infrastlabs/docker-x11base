#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
int main(){xcb_connection_t*c=xcb_connect(NULL,NULL);const xcb_setup_t*s=xcb_get_setup(c);
xcb_get_keyboard_mapping_reply_t*r=xcb_get_keyboard_mapping_reply(c,xcb_get_keyboard_mapping(c,s->min_keycode,s->max_keycode-s->min_keycode+1),NULL);
uint8_t per=r->keysyms_per_keycode;uint32_t*ks=xcb_get_keyboard_mapping_keysyms(r);
printf("min=%d max=%d per=%d\n",s->min_keycode,s->max_keycode,per);
for(int kc=8;kc<=40;kc++){int row=(kc-s->min_keycode)*per;printf("kc %d:",kc);for(int j=0;j<per;j++)printf(" 0x%x",ks[row+j]);printf("\n");}
return 0;}
