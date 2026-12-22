#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc,char**argv){
  if(argc<2)return 2;
  xcb_connection_t*c=xcb_connect(NULL,NULL);
  if(xcb_connection_has_error(c)){puts("err");return 1;}
  xcb_window_t w=(xcb_window_t)strtoul(argv[1],0,0);
  xcb_set_input_focus(c, XCB_INPUT_FOCUS_POINTER_ROOT, w, XCB_CURRENT_TIME);
  xcb_flush(c);
  xcb_get_input_focus_reply_t*r=xcb_get_input_focus_reply(c,xcb_get_input_focus(c),0);
  if(r){printf("focus=0x%x\n",r->focus);free(r);}
  xcb_disconnect(c);
  return 0;
}
