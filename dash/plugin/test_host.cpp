// Pretends to be the game: loads dash_telemetry.dll, collects its callbacks,
// feeds a few values and frame_end events, so the UDP path can be checked in
// Wine without ETS2.  usage (in Wine): test_host.exe path\to\dash_telemetry.dll
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include "scssdk_telemetry.h"

struct Chan { const char *name; scs_telemetry_channel_callback_t cb; scs_context_t ctx; };
static Chan chans[128];
static int nchans;
static scs_telemetry_event_callback_t events[8];

static SCSAPI_RESULT reg_event(const scs_event_t e, const scs_telemetry_event_callback_t cb, const scs_context_t)
{ if (e < 8) events[e] = cb; return SCS_RESULT_ok; }
static SCSAPI_RESULT unreg_event(const scs_event_t) { return SCS_RESULT_ok; }
static SCSAPI_RESULT reg_chan(const scs_string_t n, const scs_u32_t, const scs_value_type_t, const scs_u32_t,
                              const scs_telemetry_channel_callback_t cb, const scs_context_t ctx)
{ if (nchans < 128) chans[nchans++] = { n, cb, ctx }; return SCS_RESULT_ok; }
static SCSAPI_RESULT unreg_chan(const scs_string_t, const scs_u32_t, const scs_value_type_t) { return SCS_RESULT_ok; }
static SCSAPI_VOID log_fn(const scs_log_type_t, const scs_string_t m) { printf("game log: %s\n", m); }

static void feed_float(const char *name, float v)
{
	scs_value_t val; memset(&val, 0, sizeof val); val.type = SCS_VALUE_TYPE_float; val.value_float.value = v;
	for (int i = 0; i < nchans; i++) if (!strcmp(chans[i].name, name)) chans[i].cb(name, SCS_U32_NIL, &val, chans[i].ctx);
}

int main(int argc, char **argv)
{
	HMODULE m = LoadLibraryA(argc > 1 ? argv[1] : "dash_telemetry.dll");
	if (!m) { printf("LoadLibrary failed %lu\n", GetLastError()); return 1; }
	typedef SCSAPI_RESULT (*init_t)(scs_u32_t, const scs_telemetry_init_params_t *);
	init_t init = (init_t)GetProcAddress(m, "scs_telemetry_init");
	if (!init) { printf("no scs_telemetry_init\n"); return 1; }
	scs_telemetry_init_params_v100_t p; memset(&p, 0, sizeof p);
	p.common.game_name = "Euro Truck Simulator 2"; p.common.game_id = "eut2"; p.common.log = log_fn;
	p.register_for_event = reg_event; p.unregister_from_event = unreg_event;
	p.register_for_channel = reg_chan; p.unregister_from_channel = unreg_chan;
	printf("init -> %d, %d channels\n", init(SCS_TELEMETRY_VERSION_1_01, &p), nchans);
	if (events[SCS_TELEMETRY_EVENT_started]) events[SCS_TELEMETRY_EVENT_started](SCS_TELEMETRY_EVENT_started, NULL, NULL);
	for (int i = 0; i < 60; i++) {
		feed_float("truck.speed", 15.0f + i * 0.2f);
		feed_float("truck.engine.rpm", 1200.0f + i * 5);
		if (events[SCS_TELEMETRY_EVENT_frame_end]) events[SCS_TELEMETRY_EVENT_frame_end](SCS_TELEMETRY_EVENT_frame_end, NULL, NULL);
		Sleep(50);
	}
	printf("done\n");
	return 0;
}
