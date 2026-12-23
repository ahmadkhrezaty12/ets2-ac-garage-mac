// ETS2 telemetry plugin for the phone dashboard.
//
// The game loads every DLL in bin/win_x64/plugins and calls scs_telemetry_init.
// We register for the channels and events the dashboard shows, keep the latest
// values, and about 20 times a second send them as one JSON line over UDP to
// 127.0.0.1:30101. Wine maps that socket onto the Mac's own loopback, where
// dash/server.py listens and forwards the data to the phone.

#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>
#include <string.h>

#include "scssdk_telemetry.h"
#include "eurotrucks2/scssdk_eut2.h"
#include "eurotrucks2/scssdk_telemetry_eut2.h"
#include "common/scssdk_telemetry_common_configs.h"
#include "common/scssdk_telemetry_common_channels.h"
#include "common/scssdk_telemetry_common_gameplay_events.h"
#include "common/scssdk_telemetry_truck_common_channels.h"
#include "common/scssdk_telemetry_trailer_common_channels.h"
#include "common/scssdk_telemetry_job_common_channels.h"

static const unsigned short DASH_PORT = 30101;
static const ULONGLONG SEND_EVERY_MS = 50;

struct Telemetry {
	float speed, cruise, rpm, fuel, fuel_range, fuel_avg;
	float nav_distance, nav_time, speed_limit, air_pressure, water_temp;
	float wear_engine, wear_transmission, wear_cabin, wear_chassis, wear_wheels;
	float trailer_wear_body, trailer_wear_chassis, trailer_wear_wheels, cargo_damage;
	float odometer, local_scale, throttle, brake;
	scs_s32_t gear, displayed_gear, rest_stop;
	scs_u32_t game_time, retarder;
	bool parking_brake, motor_brake, lblinker, rblinker, hazard, low_beam, high_beam, beacon;
	bool engine_on, electric_on, fuel_warning, air_warning;
	double x, y, z;
	float heading;
};

struct Config {
	char brand[64], name[64];
	float fuel_capacity, rpm_limit;
	scs_u32_t gears_forward;
	bool has_job, cargo_loaded;
	char cargo[96], source_city[64], source_company[64], dest_city[64], dest_company[64];
	scs_u64_t income;
	scs_u32_t delivery_time, planned_km;
	float cargo_mass;
};

struct LastEvent {
	unsigned seq;
	char kind[24];
	char text[96];
	long long amount;
};

static Telemetry tel;
static Config cfg;
static LastEvent ev;
static bool paused = true;
static SOCKET sock = INVALID_SOCKET;
static sockaddr_in dest;
static ULONGLONG last_send;
static scs_log_t game_log;

// --- channel callbacks ------------------------------------------------------

static SCSAPI_VOID store_float(const scs_string_t, const scs_u32_t, const scs_value_t *const v, const scs_context_t ctx)
{
	*static_cast<float *>(ctx) = v ? v->value_float.value : 0.0f;
}

static SCSAPI_VOID store_s32(const scs_string_t, const scs_u32_t, const scs_value_t *const v, const scs_context_t ctx)
{
	*static_cast<scs_s32_t *>(ctx) = v ? v->value_s32.value : 0;
}

static SCSAPI_VOID store_u32(const scs_string_t, const scs_u32_t, const scs_value_t *const v, const scs_context_t ctx)
{
	*static_cast<scs_u32_t *>(ctx) = v ? v->value_u32.value : 0;
}

static SCSAPI_VOID store_bool(const scs_string_t, const scs_u32_t, const scs_value_t *const v, const scs_context_t ctx)
{
	*static_cast<bool *>(ctx) = v ? v->value_bool.value != 0 : false;
}

static SCSAPI_VOID store_placement(const scs_string_t, const scs_u32_t, const scs_value_t *const v, const scs_context_t)
{
	if (!v) return;
	tel.x = v->value_dplacement.position.x;
	tel.y = v->value_dplacement.position.y;
	tel.z = v->value_dplacement.position.z;
	tel.heading = v->value_dplacement.orientation.heading;
}

// --- helpers ----------------------------------------------------------------

static float fmax3(float a, float b, float c) { float m = a > b ? a : b; return m > c ? m : c; }

static void copy_str(char *dst, size_t size, const char *src)
{
	if (!src) src = "";
	strncpy(dst, src, size - 1);
	dst[size - 1] = 0;
}

// Appends a JSON string literal for s to the buffer at *p.
static void json_str(char *&p, char *end, const char *s)
{
	if (p >= end - 2) return;
	*p++ = '"';
	for (; *s && p < end - 8; ++s) {
		unsigned char c = static_cast<unsigned char>(*s);
		if (c == '"' || c == '\\') { *p++ = '\\'; *p++ = static_cast<char>(c); }
		else if (c < 0x20) p += sprintf(p, "\\u%04x", c);
		else *p++ = static_cast<char>(c);
	}
	*p++ = '"';
	*p = 0;
}

#define PUT(...) do { if (p < end) p += _snprintf(p, end - p, __VA_ARGS__); } while (0)

static void send_state()
{
	if (sock == INVALID_SOCKET) return;
	static char buf[4096];
	char *p = buf, *end = buf + sizeof buf - 1;

	PUT("{\"v\":1,\"paused\":%d,\"speed\":%.2f,\"cruise\":%.2f,\"rpm\":%.0f,\"rpmMax\":%.0f,"
	    "\"gear\":%d,\"dgear\":%d,\"gears\":%u,",
	    paused ? 1 : 0, tel.speed, tel.cruise, tel.rpm, cfg.rpm_limit,
	    tel.gear, tel.displayed_gear, cfg.gears_forward);
	PUT("\"fuel\":%.1f,\"fuelCap\":%.1f,\"fuelRange\":%.1f,\"fuelAvg\":%.4f,\"fuelWarn\":%d,",
	    tel.fuel, cfg.fuel_capacity, tel.fuel_range, tel.fuel_avg, tel.fuel_warning ? 1 : 0);
	PUT("\"navDist\":%.0f,\"navTime\":%.0f,\"limit\":%.2f,\"gameTime\":%u,\"rest\":%d,\"scale\":%.1f,",
	    tel.nav_distance, tel.nav_time, tel.speed_limit, tel.game_time, tel.rest_stop, tel.local_scale);
	PUT("\"pbrake\":%d,\"mbrake\":%d,\"retarder\":%u,\"lb\":%d,\"rb\":%d,\"hazard\":%d,"
	    "\"low\":%d,\"high\":%d,\"beacon\":%d,\"engine\":%d,\"electric\":%d,\"air\":%.1f,\"airWarn\":%d,"
	    "\"water\":%.0f,\"throttle\":%.2f,\"brake\":%.2f,\"odo\":%.0f,",
	    tel.parking_brake, tel.motor_brake, tel.retarder, tel.lblinker, tel.rblinker, tel.hazard,
	    tel.low_beam, tel.high_beam, tel.beacon, tel.engine_on, tel.electric_on, tel.air_pressure,
	    tel.air_warning, tel.water_temp, tel.throttle, tel.brake, tel.odometer);
	PUT("\"wear\":{\"engine\":%.3f,\"trans\":%.3f,\"cabin\":%.3f,\"chassis\":%.3f,\"wheels\":%.3f,"
	    "\"trailer\":%.3f,\"cargo\":%.3f},",
	    tel.wear_engine, tel.wear_transmission, tel.wear_cabin, tel.wear_chassis, tel.wear_wheels,
	    fmax3(tel.trailer_wear_body, tel.trailer_wear_chassis, tel.trailer_wear_wheels),
	    tel.cargo_damage);
	PUT("\"pos\":[%.1f,%.1f,%.1f],\"heading\":%.4f,\"truck\":", tel.x, tel.y, tel.z, tel.heading);
	{
		char t[140];
		_snprintf(t, sizeof t, "%s %s", cfg.brand, cfg.name);
		t[sizeof t - 1] = 0;
		json_str(p, end, t);
	}
	if (cfg.has_job) {
		PUT(",\"job\":{\"cargo\":"); json_str(p, end, cfg.cargo);
		PUT(",\"from\":"); json_str(p, end, cfg.source_city);
		PUT(",\"fromCo\":"); json_str(p, end, cfg.source_company);
		PUT(",\"to\":"); json_str(p, end, cfg.dest_city);
		PUT(",\"toCo\":"); json_str(p, end, cfg.dest_company);
		PUT(",\"income\":%llu,\"due\":%u,\"km\":%u,\"mass\":%.0f,\"loaded\":%d}",
		    static_cast<unsigned long long>(cfg.income), cfg.delivery_time, cfg.planned_km,
		    cfg.cargo_mass, cfg.cargo_loaded ? 1 : 0);
	} else {
		PUT(",\"job\":null");
	}
	PUT(",\"event\":{\"seq\":%u,\"kind\":", ev.seq); json_str(p, end, ev.kind);
	PUT(",\"text\":"); json_str(p, end, ev.text);
	PUT(",\"amount\":%lld}}", ev.amount);

	sendto(sock, buf, static_cast<int>(p - buf), 0, reinterpret_cast<sockaddr *>(&dest), sizeof dest);
}

// --- event callbacks --------------------------------------------------------

static SCSAPI_VOID on_frame_end(const scs_event_t, const void *const, const scs_context_t)
{
	ULONGLONG now = GetTickCount64();
	// Keep sending while paused too, but slower, so the phone knows we are alive.
	if (now - last_send < (paused ? 500 : SEND_EVERY_MS)) return;
	last_send = now;
	send_state();
}

static SCSAPI_VOID on_pause(const scs_event_t event, const void *const, const scs_context_t)
{
	paused = (event == SCS_TELEMETRY_EVENT_paused);
	send_state();
}

static SCSAPI_VOID on_config(const scs_event_t, const void *const info, const scs_context_t)
{
	const scs_telemetry_configuration_t *c = static_cast<const scs_telemetry_configuration_t *>(info);
	if (!c || !c->id) return;

	if (strcmp(c->id, SCS_TELEMETRY_CONFIG_truck) == 0) {
		cfg.brand[0] = cfg.name[0] = 0;
		for (const scs_named_value_t *a = c->attributes; a && a->name; ++a) {
			if (!strcmp(a->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_brand)) copy_str(cfg.brand, sizeof cfg.brand, a->value.value_string.value);
			else if (!strcmp(a->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_name)) copy_str(cfg.name, sizeof cfg.name, a->value.value_string.value);
			else if (!strcmp(a->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_fuel_capacity)) cfg.fuel_capacity = a->value.value_float.value;
			else if (!strcmp(a->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_rpm_limit)) cfg.rpm_limit = a->value.value_float.value;
			else if (!strcmp(a->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_forward_gear_count)) cfg.gears_forward = a->value.value_u32.value;
		}
	} else if (strcmp(c->id, SCS_TELEMETRY_CONFIG_job) == 0) {
		cfg.has_job = c->attributes && c->attributes->name;
		cfg.cargo[0] = cfg.source_city[0] = cfg.source_company[0] = cfg.dest_city[0] = cfg.dest_company[0] = 0;
		cfg.income = 0; cfg.delivery_time = 0; cfg.planned_km = 0; cfg.cargo_mass = 0; cfg.cargo_loaded = false;
		for (const scs_named_value_t *a = c->attributes; a && a->name; ++a) {
			const char *n = a->name;
			if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_cargo)) copy_str(cfg.cargo, sizeof cfg.cargo, a->value.value_string.value);
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_source_city)) copy_str(cfg.source_city, sizeof cfg.source_city, a->value.value_string.value);
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_source_company)) copy_str(cfg.source_company, sizeof cfg.source_company, a->value.value_string.value);
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_destination_city)) copy_str(cfg.dest_city, sizeof cfg.dest_city, a->value.value_string.value);
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_destination_company)) copy_str(cfg.dest_company, sizeof cfg.dest_company, a->value.value_string.value);
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_income)) cfg.income = a->value.value_u64.value;
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_delivery_time)) cfg.delivery_time = a->value.value_u32.value;
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_planned_distance_km)) cfg.planned_km = a->value.value_u32.value;
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_cargo_mass)) cfg.cargo_mass = a->value.value_float.value;
			else if (!strcmp(n, SCS_TELEMETRY_CONFIG_ATTRIBUTE_is_cargo_loaded)) cfg.cargo_loaded = a->value.value_bool.value != 0;
		}
	}
}

static long long attr_amount(const scs_named_value_t *a)
{
	if (a->value.type == SCS_VALUE_TYPE_s64) return a->value.value_s64.value;
	if (a->value.type == SCS_VALUE_TYPE_u64) return static_cast<long long>(a->value.value_u64.value);
	if (a->value.type == SCS_VALUE_TYPE_s32) return a->value.value_s32.value;
	if (a->value.type == SCS_VALUE_TYPE_u32) return a->value.value_u32.value;
	return 0;
}

static SCSAPI_VOID on_gameplay(const scs_event_t, const void *const info, const scs_context_t)
{
	const scs_telemetry_gameplay_event_t *g = static_cast<const scs_telemetry_gameplay_event_t *>(info);
	if (!g || !g->id) return;
	ev.seq++;
	copy_str(ev.kind, sizeof ev.kind, g->id);
	ev.text[0] = 0;
	ev.amount = 0;
	for (const scs_named_value_t *a = g->attributes; a && a->name; ++a) {
		const char *n = a->name;
		if (!strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_fine_offence) ||
		    !strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_target_name))
			copy_str(ev.text, sizeof ev.text, a->value.value_string.value);
		else if (!strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_fine_amount) ||
		         !strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_revenue) ||
		         !strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_pay_amount) ||
		         !strcmp(n, SCS_TELEMETRY_GAMEPLAY_EVENT_ATTRIBUTE_cancel_penalty))
			ev.amount = attr_amount(a);
	}
	send_state();
}

// --- init / shutdown --------------------------------------------------------

extern "C" SCSAPI_RESULT scs_telemetry_init(const scs_u32_t version, const scs_telemetry_init_params_t *const params)
{
	if (version != SCS_TELEMETRY_VERSION_1_01 && version != SCS_TELEMETRY_VERSION_1_00)
		return SCS_RESULT_unsupported;
	const scs_telemetry_init_params_v100_t *const ip = static_cast<const scs_telemetry_init_params_v100_t *>(params);
	game_log = ip->common.log;

	memset(&tel, 0, sizeof tel);
	memset(&cfg, 0, sizeof cfg);
	memset(&ev, 0, sizeof ev);
	tel.local_scale = 1.0f;

	ip->register_for_event(SCS_TELEMETRY_EVENT_frame_end, on_frame_end, NULL);
	ip->register_for_event(SCS_TELEMETRY_EVENT_paused, on_pause, NULL);
	ip->register_for_event(SCS_TELEMETRY_EVENT_started, on_pause, NULL);
	ip->register_for_event(SCS_TELEMETRY_EVENT_configuration, on_config, NULL);
	if (version >= SCS_TELEMETRY_VERSION_1_01)
		ip->register_for_event(SCS_TELEMETRY_EVENT_gameplay, on_gameplay, NULL);

#define CH(name, type, fn, field) \
	ip->register_for_channel(name, SCS_U32_NIL, SCS_VALUE_TYPE_##type, SCS_TELEMETRY_CHANNEL_FLAG_none, fn, &tel.field)

	ip->register_for_channel(SCS_TELEMETRY_TRUCK_CHANNEL_world_placement, SCS_U32_NIL, SCS_VALUE_TYPE_dplacement,
	                         SCS_TELEMETRY_CHANNEL_FLAG_none, store_placement, NULL);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_speed, float, store_float, speed);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_cruise_control, float, store_float, cruise);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_engine_rpm, float, store_float, rpm);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_engine_gear, s32, store_s32, gear);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_displayed_gear, s32, store_s32, displayed_gear);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_fuel, float, store_float, fuel);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_fuel_range, float, store_float, fuel_range);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_fuel_average_consumption, float, store_float, fuel_avg);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_fuel_warning, bool, store_bool, fuel_warning);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_navigation_distance, float, store_float, nav_distance);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_navigation_time, float, store_float, nav_time);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_navigation_speed_limit, float, store_float, speed_limit);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_parking_brake, bool, store_bool, parking_brake);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_motor_brake, bool, store_bool, motor_brake);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_retarder_level, u32, store_u32, retarder);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_light_lblinker, bool, store_bool, lblinker);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_light_rblinker, bool, store_bool, rblinker);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_hazard_warning, bool, store_bool, hazard);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_light_low_beam, bool, store_bool, low_beam);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_light_high_beam, bool, store_bool, high_beam);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_light_beacon, bool, store_bool, beacon);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_engine_enabled, bool, store_bool, engine_on);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_electric_enabled, bool, store_bool, electric_on);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_brake_air_pressure, float, store_float, air_pressure);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_brake_air_pressure_warning, bool, store_bool, air_warning);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_water_temperature, float, store_float, water_temp);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_effective_throttle, float, store_float, throttle);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_effective_brake, float, store_float, brake);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_odometer, float, store_float, odometer);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_wear_engine, float, store_float, wear_engine);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_wear_transmission, float, store_float, wear_transmission);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_wear_cabin, float, store_float, wear_cabin);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_wear_chassis, float, store_float, wear_chassis);
	CH(SCS_TELEMETRY_TRUCK_CHANNEL_wear_wheels, float, store_float, wear_wheels);
	CH(SCS_TELEMETRY_CHANNEL_game_time, u32, store_u32, game_time);
	CH(SCS_TELEMETRY_CHANNEL_next_rest_stop, s32, store_s32, rest_stop);
	CH(SCS_TELEMETRY_CHANNEL_local_scale, float, store_float, local_scale);
	CH(SCS_TELEMETRY_JOB_CHANNEL_cargo_damage, float, store_float, cargo_damage);
	// Trailer channels are indexed per trailer: "trailer.0.wear.body" etc. in 1.14.
	ip->register_for_channel("trailer.0.wear.body", SCS_U32_NIL, SCS_VALUE_TYPE_float, SCS_TELEMETRY_CHANNEL_FLAG_none, store_float, &tel.trailer_wear_body);
	ip->register_for_channel("trailer.0.wear.chassis", SCS_U32_NIL, SCS_VALUE_TYPE_float, SCS_TELEMETRY_CHANNEL_FLAG_none, store_float, &tel.trailer_wear_chassis);
	ip->register_for_channel("trailer.0.wear.wheels", SCS_U32_NIL, SCS_VALUE_TYPE_float, SCS_TELEMETRY_CHANNEL_FLAG_none, store_float, &tel.trailer_wear_wheels);
#undef CH

	WSADATA wsa;
	if (WSAStartup(MAKEWORD(2, 2), &wsa) == 0) {
		sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
		u_long nonblocking = 1;
		if (sock != INVALID_SOCKET) ioctlsocket(sock, FIONBIO, &nonblocking);
	}
	memset(&dest, 0, sizeof dest);
	dest.sin_family = AF_INET;
	dest.sin_port = htons(DASH_PORT);
	dest.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

	if (game_log)
		game_log(SCS_LOG_TYPE_message, sock != INVALID_SOCKET
		         ? "[dash] phone dashboard telemetry -> udp 127.0.0.1:30101"
		         : "[dash] could not open a UDP socket");
	paused = true;
	return SCS_RESULT_ok;
}

extern "C" SCSAPI_VOID scs_telemetry_shutdown(void)
{
	if (sock != INVALID_SOCKET) {
		closesocket(sock);
		sock = INVALID_SOCKET;
		WSACleanup();
	}
}

BOOL APIENTRY DllMain(HMODULE, DWORD, LPVOID)
{
	return TRUE;
}
