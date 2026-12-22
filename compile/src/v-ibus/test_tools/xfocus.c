#include <xcb/xcb.h>
#include <stdio.h>
int main(int argc,char**argv){xcb_connection_t*c=xcb_connect(argc>1?argv[1]:"",0);if(xcb_connection_has_error(c)){puts("err");return 1;}xcb_get_input_focus_reply_t*r=xcb_get_input_focus_reply(c,xcb_get_input_focus(c),0);if(r){printf("focus=0x%x revert=0x%x\n",r->focus,r->revert_to);free(r);}xcb_disconnect(c);return 0;}
