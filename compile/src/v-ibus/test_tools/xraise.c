#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc,char**argv){
  if(argc<2)return 2;
  xcb_connection_t*c=xcb_connect(NULL,NULL);
  if(xcb_connection_has_error(c)){puts("err");return 1;}
  xcb_window_t w=(xcb_window_t)strtoul(argv[1],0,0);
  uint32_t vals[]={ XCB_STACK_MODE_ABOVE };
  xcb_configure_window(c, w, XCB_CONFIG_WINDOW_STACK_MODE, vals);
  xcb_flush(c); xcb_disconnect(c); return 0;
}
