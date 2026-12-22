#include <xcb/xcb.h>
#include <xcb/xtest.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(){
 xcb_connection_t*c=xcb_connect(NULL,NULL);if(xcb_connection_has_error(c))return 1;
 for(int kc=8;kc<=255;kc++) xcb_test_fake_input(c,XCB_KEY_RELEASE,kc,XCB_CURRENT_TIME,0,0,0,0);
 for(int b=1;b<=5;b++) xcb_test_fake_input(c,XCB_BUTTON_RELEASE,b,XCB_CURRENT_TIME,0,0,0,0);
 xcb_flush(c);
 free(xcb_get_input_focus_reply(c,xcb_get_input_focus(c),NULL));
 usleep(200000);
 xcb_disconnect(c); printf("reset done\n"); return 0;}
