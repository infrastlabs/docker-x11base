#include <ibus.h>
#include <stdio.h>
#include <unistd.h>
static const char *tag="init";
static void on_lookup(IBusInputContext *ic, IBusLookupTable *t, gboolean visible, gpointer d){
  if(!t) return;
  const char *c0="";
  if(ibus_lookup_table_get_number_of_candidates(t)>0){ IBusText *c=ibus_lookup_table_get_candidate(t,0); if(c) c0=ibus_text_get_text(c); }
  g_printerr("ENT[%s] lookup visible=%d ncand=%u cur=%u c0=[%s]\n",tag,visible,
    ibus_lookup_table_get_number_of_candidates(t),ibus_lookup_table_get_cursor_pos(t),c0?c0:"");
}
static void on_commit(IBusInputContext *ic, IBusText *text, gpointer d){
  g_printerr("ENT[%s] COMMIT=[%s]\n",tag,text?ibus_text_get_text(text):"");
}
static void on_prop(IBusEngine *e, IBusProperty *p, gpointer d){
  g_printerr("ENT[%s] PROP key=%s label=%s\n",tag,ibus_property_get_key(p), ibus_property_get_label(p)?ibus_text_get_text(ibus_property_get_label(p)):"");
}
static void on_visible_prop(IBusEngine *e, IBusPropList *pl, gpointer d){
  g_printerr("ENT[%s] PROPLIST\n",tag);
}
static void pump(int ms){ gint64 e=g_get_monotonic_time()+ms*1000; while(g_get_monotonic_time()<e){ while(g_main_context_iteration(NULL,FALSE)){} g_usleep(20000);} }
static void key(IBusInputContext *ic, guint kv, int mods, const char *t){
  tag=t;
  ibus_input_context_process_key_event(ic,kv,0,mods); pump(120);
  ibus_input_context_process_key_event(ic,kv,0,mods|IBUS_RELEASE_MASK); pump(200);
  pump(300);
}
int main(void){
  ibus_init(); IBusBus *bus=ibus_bus_new(); if(!ibus_bus_is_connected(bus)){g_printerr("no bus\n");return 1;}
  IBusInputContext *ic=ibus_bus_create_input_context(bus,"enter-test-kp");
  ibus_input_context_set_capabilities(ic, IBUS_CAP_FOCUS|IBUS_CAP_PREEDIT_TEXT|IBUS_CAP_LOOKUP_TABLE);
  g_signal_connect(ic,"update-lookup-table",G_CALLBACK(on_lookup),NULL);
  g_signal_connect(ic,"commit-text",G_CALLBACK(on_commit),NULL);
  g_signal_connect(ic,"update-property",G_CALLBACK(on_prop),NULL);
  ibus_input_context_focus_in(ic); pump(300);
  ibus_input_context_set_cursor_location(ic,150,300,1,16);
  ibus_bus_set_global_engine(bus,"rime"); pump(1500);
  const char *s="nihao";
  for(int i=0;s[i];i++){ char tg[16]; snprintf(tg,sizeof tg,"type-%c",s[i]); key(ic,(guint)s[i],0,tg); }
  key(ic,0xff8d,0,"RETURN-after-nihao");
  pump(300);
  key(ic,0xffc1,0,"F4-open-schema");
  key(ic,0xff54,0,"Down-in-schema");
  key(ic,0xff8d,0,"RETURN-in-schema");
  pump(800);
  tag="end";
  g_object_unref(ic); g_object_unref(bus); return 0;
}
