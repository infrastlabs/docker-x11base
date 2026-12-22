#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static xcb_atom_t atom(xcb_connection_t *c, const char *n){ xcb_intern_atom_reply_t *r=xcb_intern_atom_reply(c,xcb_intern_atom(c,0,strlen(n),n),0); xcb_atom_t a=r?r->atom:0; free(r); return a; }
static char *getprop(xcb_connection_t *c, xcb_window_t w, xcb_atom_t prop, xcb_atom_t type, int maxlen){
    xcb_get_property_reply_t *r=xcb_get_property_reply(c,xcb_get_property(c,0,w,prop,type,0,maxlen),0);
    if(!r||r->type==XCB_ATOM_NONE){ free(r); return NULL; }
    int len=xcb_get_property_value_length(r);
    char *s=calloc(1,len+1); memcpy(s,xcb_get_property_value(r),len); free(r); return s;
}
static void walk(xcb_connection_t *c, xcb_window_t w, int depth, xcb_atom_t a_pid, xcb_atom_t a_name, xcb_atom_t a_xembed, xcb_atom_t a_netname){
    xcb_get_geometry_reply_t *g=xcb_get_geometry_reply(c,xcb_get_geometry(c,w),0);
    xcb_get_window_attributes_reply_t *a=xcb_get_window_attributes_reply(c,xcb_get_window_attributes(c,w),0);
    char *nm=getprop(c,w,a_name,XCB_ATOM_STRING,256);
    char *nn=getprop(c,w,a_netname,atom(c,"UTF8_STRING"),256);
    uint32_t *pid=(uint32_t*)getprop(c,w,a_pid,XCB_ATOM_CARDINAL,4);
    uint32_t *xe=(uint32_t*)getprop(c,w,a_xembed,a_xembed,8);
    printf("%*s0x%x geom=%dx%d+%d+%d map=%d ovr=%d pid=%u name=[%s][%s]", depth*2,"", w,
      g?g->width:-1,g?g->height:-1,g?g->x:-1,g?g->y:-1,a?a->map_state:-1,a?a->override_redirect:-1,
      pid?*pid:0, nm?nm:"", nn?nn:"");
    if(xe) printf(" xembed_info=[%u,%u]", xe[0], xe[1]);
    printf("\n");
    free(g); free(a); free(nm); free(nn); free(pid); free(xe);
    xcb_query_tree_reply_t *tr=xcb_query_tree_reply(c,xcb_query_tree(c,w),0);
    if(tr){ int n=xcb_query_tree_children_length(tr); xcb_window_t *kids=xcb_query_tree_children(tr);
      for(int i=0;i<n;i++) walk(c,kids[i],depth+1,a_pid,a_name,a_xembed,a_netname);
      free(tr);
    }
}
int main(int argc,char**argv){
    xcb_connection_t *c=xcb_connect(argc>1?argv[1]:"", NULL);
    if(xcb_connection_has_error(c)){fprintf(stderr,"connect fail\n");return 1;}
    xcb_screen_t *s=xcb_setup_roots_iterator(xcb_get_setup(c)).data;
    walk(c,s->root,0,atom(c,"_NET_WM_PID"),atom(c,"WM_NAME"),atom(c,"_XEMBED_INFO"),atom(c,"_NET_WM_NAME"));
    xcb_disconnect(c); return 0;
}
