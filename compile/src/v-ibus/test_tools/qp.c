#include <xcb/xcb.h>
#include <stdio.h>
int main(void){
  xcb_connection_t *c=xcb_connect(NULL,NULL);
  xcb_screen_t *s=xcb_setup_roots_iterator(xcb_get_setup(c)).data;
  xcb_query_pointer_reply_t *r=xcb_query_pointer_reply(c,xcb_query_pointer(c,s->root),NULL);
  if(r) printf("pointer %d,%d child=0x%x root=%dx%d\n", r->root_x, r->root_y, r->child, s->width_in_pixels, s->height_in_pixels);
  xcb_get_geometry_reply_t *g=xcb_get_geometry_reply(c,xcb_get_geometry(c,s->root),NULL);
  if(g) printf("root geom %dx%d\n", g->width, g->height);
  return 0;
}
