#include <ibus.h>
#include <stdio.h>
#include <unistd.h>
static const char *tag="init";
static void on_lookup(IBusInputContext *ic, IBusLookupTable *t, gboolean visible, gpointer d){
  if(!t) return;
  g_printerr("FOCUS[%s] visible=%d ncand=%u cur=%u\n", tag, visible,
    ibus_lookup_table_get_number_of_candidates(t),
    ibus_lookup_table_get_cursor_pos(t));
}
static void pump(int ms){ gint64 e=g_get_monotonic_time()+ms*1000; while(g_get_monotonic_time()<e){ while(g_main_context_iteration(NULL,FALSE)){} g_usleep(20000);} }
int main(void){
  ibus_init(); IBusBus *bus=ibus_bus_new(); if(!ibus_bus_is_connected(bus)){g_printerr("no bus\n");return 1;}
  IBusInputContext *ic=ibus_bus_create_input_context(bus,"focus-test");
  ibus_input_context_set_capabilities(ic, IBUS_CAP_FOCUS|IBUS_CAP_PREEDIT_TEXT|IBUS_CAP_LOOKUP_TABLE);
  g_signal_connect(ic,"update-lookup-table",G_CALLBACK(on_lookup),NULL);
  tag="focus-in"; ibus_input_context_focus_in(ic); pump(300);
  ibus_input_context_set_cursor_location(ic,120,220,1,16);
  ibus_bus_set_global_engine(bus,"rime"); pump(1200);
  tag="type-nihao";
  const char *s="nihao";
  for(int i=0;s[i];i++){ ibus_input_context_process_key_event(ic,(guint)s[i],0,0); pump(100); ibus_input_context_process_key_event(ic,(guint)s[i],0,1); pump(100);} 
  pump(500);
  tag="focus-out"; ibus_input_context_focus_out(ic); pump(600);
  tag="focus-in-again"; ibus_input_context_focus_in(ic); pump(800);
  g_object_unref(ic); g_object_unref(bus); return 0;
}
