#include <xcb/xcb.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
int main(int argc,char**argv){
  if(argc<2) return 2;
  xcb_connection_t *c=xcb_connect(NULL,NULL);
  if(xcb_connection_has_error(c)) return 1;
  xcb_screen_t *s=xcb_setup_roots_iterator(xcb_get_setup(c)).data;
  xcb_window_t w=strtoul(argv[1],0,0);
  xcb_button_press_event_t ev; memset(&ev,0,sizeof ev);
  ev.response_type=XCB_BUTTON_PRESS; ev.detail=1; ev.event=w; ev.event_x=8; ev.event_y=8; ev.root=s->root; ev.root_x=1223; ev.root_y=12; ev.same_screen=1;
  xcb_send_event(c,0,w,XCB_EVENT_MASK_BUTTON_PRESS,(char*)&ev);
  free(xcb_get_input_focus_reply(c,xcb_get_input_focus(c),NULL));
  xcb_disconnect(c); return 0;
}
