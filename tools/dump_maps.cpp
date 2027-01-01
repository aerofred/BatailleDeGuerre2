// Releve les plans des cartes de BattleOfDuty (la specification) : pour chaque carte, un fichier
// tools/plans/<nom>.json (blocs, toits, echelles, batiments, apparitions, mission...) et un fichier
// tools/plans/<nom>.bin (relief et revetement du sol, abords compris). tools/build_map.py en fait les
// scenes Godot. Se compile contre les sources de BattleOfDuty, sans les modifier : voir tools/dump_maps.sh.
//
// Repere : celui de BattleOfDuty (x a droite, y en haut, z vers l'avant) ; la conversion se fait a l'ecriture
// des scenes (mapkit).
#include "game/Cableway.h"
#include "game/Map.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

using namespace bod;

namespace {

struct Json {
    std::string s;
    bool comma = false;

    void sep()
    {
        if (comma)
            s += ',';
        comma = true;
    }
    void key(const char* k)
    {
        sep();
        s += '"';
        s += k;
        s += "\":";
        comma = false;
    }
    void num(double v)
    {
        sep();
        char buf[40];
        std::snprintf(buf, sizeof buf, "%.4f", v);
        char* end = buf + std::strlen(buf) - 1;
        while (end > buf && *end == '0')
            *end-- = 0;
        if (*end == '.')
            *end = 0;
        s += std::strcmp(buf, "-0") == 0 ? "0" : buf;
    }
    void str(const std::string& v)
    {
        sep();
        s += '"';
        for (char c : v) {
            if (c == '"' || c == '\\')
                s += '\\';
            s += c;
        }
        s += '"';
    }
    void open(char c)
    {
        sep();
        s += c;
        comma = false;
    }
    void close(char c)
    {
        s += c;
        comma = true;
    }
    void vec(const Vec3& v)
    {
        open('[');
        num(v.x);
        num(v.y);
        num(v.z);
        close(']');
    }
    void box(const AABB& b)
    {
        open('[');
        num(b.min.x);
        num(b.min.y);
        num(b.min.z);
        num(b.max.x);
        num(b.max.y);
        num(b.max.z);
        close(']');
    }
    void kn(const char* k, double v)
    {
        key(k);
        num(v);
    }
    void kv(const char* k, const Vec3& v)
    {
        key(k);
        vec(v);
    }
    void kvs(const char* k, const std::vector<Vec3>& list)
    {
        key(k);
        open('[');
        for (const Vec3& v : list)
            vec(v);
        close(']');
    }
};

const char* kStyles[] = {
    "auto", "house", "church", "tower", "wall", "step", "fountain", "stall", "crate", "pillar", "hall_roof", "tree", "hay", "cart",
    "house_wall", "floor", "roof", "ladder",
    "container", "barrier", "fuel_tank", "control_tower", "tower_cab", "radar", "car", "desk", "column", "aircraft",
    "fence", "hedge",
    "bridge", "radio_mast", "pine",
    "ship_hull", "ship_deck", "railing", "gangway", "machinery", "crane", "bollard", "lamppost", "quay_edge", "bunk", "cabin_desk",
    "wagon", "pallet", "ship_bow", "stair_rail",
    "deck", "stone_wall", "boulder", "snow_fence", "pylon", "woodpile", "chalet_house", "machine", "station_tower", "radome", "mast",
    "tower_rail"};

void posts(Json& j, const char* k, const std::vector<RaidPost>& list)
{
    j.key(k);
    j.open('[');
    for (const RaidPost& p : list) {
        j.open('{');
        j.kv("pos", p.pos);
        j.kv("watch", p.watch);
        j.close('}');
    }
    j.close(']');
}

void graph(Json& j, const char* k, const NavGraph& g)
{
    j.key(k);
    j.open('{');
    j.key("nodes");
    j.open('[');
    for (const NavNode& n : g.nodes)
        j.vec(n.pos);
    j.close(']');
    j.key("links");
    j.open('[');
    for (size_t a = 0; a < g.nodes.size(); ++a)
        for (uint32_t b : g.nodes[a].links)
            if (b > a) {
                j.num(static_cast<double>(a));
                j.num(b);
            }
    j.close(']');
    j.close('}');
}

void dump(uint8_t id, const char* file, const std::string& dir)
{
    const MapData m = buildMap(id);
    Json j;
    j.open('{');
    j.key("name");
    j.str(m.name.empty() ? mapName(id) : m.name);
    j.kn("id", id);
    j.key("bounds");
    j.box(m.bounds);

    j.key("solids");
    j.open('[');
    for (size_t i = 0; i < m.solids.size(); ++i) {
        j.open('[');
        const AABB& b = m.solids[i];
        j.num(b.min.x);
        j.num(b.min.y);
        j.num(b.min.z);
        j.num(b.max.x);
        j.num(b.max.y);
        j.num(b.max.z);
        j.str(kStyles[static_cast<int>(m.styleOf(i))]);
        j.close(']');
    }
    j.close(']');

    j.key("slopes");
    j.open('[');
    for (const Slope& s : m.slopes) {
        j.open('[');
        j.num(s.x0);
        j.num(s.z0);
        j.num(s.x1);
        j.num(s.z1);
        j.num(s.base);
        j.num(s.low);
        j.num(s.high);
        j.num(s.rise);
        j.close(']');
    }
    j.close(']');

    j.key("ladders");
    j.open('[');
    for (const Ladder& l : m.ladders) {
        j.open('{');
        j.key("box");
        j.box(l.volume);
        j.kv("normal", l.normal);
        j.close('}');
    }
    j.close(']');

    j.key("buildings");
    j.open('[');
    for (const Building& b : m.buildings) {
        j.open('{');
        j.key("box");
        j.box(b.box);
        j.kn("kind", static_cast<int>(b.kind));
        j.kn("first", b.firstSolid);
        j.kn("count", b.solidCount);
        j.kn("upper", b.upperFloor);
        j.kn("terrace", b.terrace ? 1 : 0);
        j.key("openings");
        j.open('[');
        for (const Opening& o : b.openings) {
            j.open('[');
            j.num(o.face);
            j.num(o.along);
            j.num(o.halfWidth);
            j.num(o.bottom);
            j.num(o.top);
            j.num(o.door ? 1 : 0);
            j.num(o.lampOut ? 1 : 0);
            j.close(']');
        }
        j.close(']');
        j.close('}');
    }
    j.close(']');

    j.kn("ground", static_cast<int>(m.ground));
    j.key("ground_marks");
    j.open('[');
    for (const GroundMark& g : m.groundMarks) {
        j.open('[');
        j.num(g.center.x);
        j.num(g.center.y);
        j.num(g.center.z);
        j.num(g.half.x);
        j.num(g.half.y);
        j.num(g.half.z);
        j.num(g.edge ? 1 : 0);
        j.close(']');
    }
    j.close(']');
    j.key("railways");
    j.open('[');
    for (const Railway& r : m.railways) {
        j.open('[');
        j.num(r.x0);
        j.num(r.x1);
        j.num(r.z);
        j.close(']');
    }
    j.close(']');
    j.key("wagons");
    j.open('[');
    for (const RailWagon& w : m.wagons) {
        j.open('[');
        j.num(static_cast<int>(w.kind));
        j.num(w.x0);
        j.num(w.x1);
        j.num(w.z);
        j.num(w.paint);
        j.num(w.open ? 1 : 0);
        j.close(']');
    }
    j.close(']');
    if (m.bow.valid()) {
        j.key("bow");
        j.open('{');
        j.kn("start", m.bow.start);
        j.kn("tip_low", m.bow.tipLow);
        j.kn("tip_high", m.bow.tipHigh);
        j.kn("center_z", m.bow.centerZ);
        j.kn("half_beam", m.bow.halfBeam);
        j.kn("keel", m.bow.keel);
        j.kn("deck", m.bow.deck);
        j.kn("top", m.bow.top);
        j.kn("sheer", m.bow.sheer);
        j.kn("shell", m.bow.shell);
        j.kn("stern", m.bow.stern);
        j.close('}');
    }

    j.key("spawns");
    j.open('[');
    for (const SpawnPoint& s : m.spawns) {
        j.open('[');
        j.num(s.pos.x);
        j.num(s.pos.y);
        j.num(s.pos.z);
        j.num(s.yaw);
        j.num(static_cast<int>(s.team));
        j.close(']');
    }
    j.close(']');
    j.key("flag_bases");
    j.open('[');
    for (const Vec3& v : m.flagBases)
        j.vec(v);
    j.close(']');
    j.kvs("checkpoints", m.checkpoints);
    j.key("vehicle_spawns");
    j.open('[');
    for (const VehicleSpawn& s : m.vehicleSpawns) {
        j.open('[');
        j.num(static_cast<int>(s.type));
        j.num(s.pos.x);
        j.num(s.pos.y);
        j.num(s.pos.z);
        j.num(s.yaw);
        j.num(static_cast<int>(s.team));
        j.close(']');
    }
    j.close(']');
    j.key("aircraft");
    j.open('[');
    for (const ParkedAircraft& a : m.aircraft) {
        j.open('[');
        j.vec(a.pos);
        j.vec(a.nose);
        j.close(']');
    }
    j.close(']');
    j.key("river");
    j.open('[');
    for (const RiverPoint& r : m.river) {
        j.open('[');
        j.num(r.x);
        j.num(r.z);
        j.num(r.halfWidth);
        j.num(r.level);
        j.close(']');
    }
    j.close(']');
    j.key("water");
    j.open('[');
    for (const WaterArea& w : m.water) {
        j.open('[');
        j.num(w.x0);
        j.num(w.z0);
        j.num(w.x1);
        j.num(w.z1);
        j.num(w.level);
        j.num(w.bed);
        j.close(']');
    }
    j.close(']');
    j.kn("flank_north", m.flankNorthZ);
    j.kn("flank_south", m.flankSouthZ);
    j.kn("view_distance", m.viewDistance);
    j.kn("night", m.night ? 1 : 0);
    j.kn("overcast", m.overcast ? 1 : 0);
    j.kn("cloud_base", m.cloudBase);
    j.kn("wetness", m.wetness);
    j.kn("cumulus", m.cumulus);
    j.kn("drizzle", m.drizzle);
    j.kn("water_mist", m.waterMist);
    j.kn("winter", m.winter ? 1 : 0);
    j.kn("snowfall", m.snowfall);
    j.kn("rock_slope", m.rockSlope);

    j.key("outskirts");
    j.open('{');
    j.kn("ground", static_cast<int>(m.outskirts.ground));
    j.kn("flat", m.outskirts.flat);
    j.kn("berm", m.outskirts.berm);
    j.kn("hills", m.outskirts.hills);
    j.kn("far_bank_z", m.outskirts.farBankZ);
    j.kn("width", m.outskirtsWidth);
    j.key("scenery");
    j.open('[');
    for (const Scenery& s : m.outskirts.scenery) {
        j.open('[');
        j.num(static_cast<int>(s.kind));
        j.num(s.pos.x);
        j.num(s.pos.y);
        j.num(s.pos.z);
        j.num(s.yaw);
        j.num(s.size);
        j.close(']');
    }
    j.close(']');
    j.key("far_trees");
    j.open('[');
    for (const FarTree& t : m.outskirts.farTrees) {
        j.open('[');
        j.num(t.pos.x);
        j.num(t.pos.y);
        j.num(t.pos.z);
        j.num(t.size);
        j.num(t.variant);
        j.close(']');
    }
    j.close(']');
    j.key("skyline");
    j.open('[');
    for (const SkylineTower& t : m.outskirts.skyline) {
        j.open('[');
        j.num(t.x);
        j.num(t.z);
        j.num(t.halfX);
        j.num(t.halfZ);
        j.num(t.height);
        j.num(static_cast<int>(t.shape));
        j.num(t.facade);
        j.num(t.seed);
        j.close(']');
    }
    j.close(']');
    j.close('}');

    if (!m.cableway.heads.empty()) {
        j.key("cableway");
        j.open('{');
        j.kvs("heads", m.cableway.heads);
        j.kn("side", m.cableway.side);
        j.kn("hang", m.cableway.hang);
        j.kn("dock", m.cableway.dock);
        j.kn("length", cablewayLength(m.cableway));
        j.kn("trip_time", cabinTripTime(m.cableway));
        // Les deux cables, releves tous les 4 m (rendu et position des cabines).
        j.key("cables");
        j.open('[');
        for (int c = 0; c < 2; ++c) {
            j.open('[');
            const float len = cablewayLength(m.cableway);
            for (float s = 0.0f; s < len + 4.0f; s += 4.0f)
                j.vec(cableAt(m.cableway, std::min(s, len), cabinSide(c) * m.cableway.side));
            j.close(']');
        }
        j.close(']');
        j.close('}');
    }

    j.key("lights");
    j.open('[');
    for (const MapLight& l : m.lights) {
        j.open('{');
        j.kv("pos", l.pos);
        j.kv("color", l.color);
        j.kn("radius", l.radius);
        if (l.indoor()) {
            j.key("zone");
            j.box(l.zone);
        }
        j.kn("fixture", l.fixture ? 1 : 0);
        j.kn("grid", l.grid ? 1 : 0);
        j.kn("broken", l.broken ? 1 : 0);
        j.close('}');
    }
    j.close(']');

    graph(j, "roads", m.roads);
    j.key("nav_hints");
    j.open('[');
    for (const NavHint& h : m.navHints) {
        j.open('[');
        j.vec(h.a);
        j.vec(h.b);
        j.num(h.ladder ? 1 : 0);
        j.close(']');
    }
    j.close(']');

    const MissionLayout& ms = m.mission;
    j.key("mission");
    j.open('{');
    j.kn("scenario", static_cast<int>(ms.scenario));
    j.kn("empty", ms.empty() ? 1 : 0);
    j.key("sites");
    j.open('[');
    for (const MissionSiteLayout& s : ms.sites) {
        j.open('{');
        j.kv("center", s.center);
        j.kn("radius", s.radius);
        j.kn("garrison", s.garrison);
        j.kvs("posts", s.posts);
        j.kvs("lookouts", s.lookouts);
        j.kvs("spawns", s.spawns);
        j.kv("watch", s.watch);
        j.close('}');
    }
    j.close(']');
    j.kv("fob", ms.fob);
    j.kv("relay_target", ms.relayTarget);
    j.kvs("intel_candidates", ms.intelCandidates);
    j.kv("intel_drop", ms.intelDrop);
    j.kv("bridge_hold", ms.bridgeHold);
    j.kn("bridge_radius", ms.bridgeRadius);
    j.kvs("counter_spawns", ms.counterSpawns);
    j.kn("convoy_spawn", ms.convoySpawn);
    j.kv("convoy_end", ms.convoyEnd);
    j.kvs("depot_tanks", ms.depotTanks);
    j.kv("lz", ms.lz);
    j.kn("lz_radius", ms.lzRadius);
    j.kvs("wave_spawns", ms.waveSpawns);
    j.key("rally");
    j.open('[');
    for (const Vec3& v : ms.rally)
        j.vec(v);
    j.close(']');
    j.key("landing");
    j.open('[');
    for (const Vec3& v : ms.landing)
        j.vec(v);
    j.close(']');
    j.key("patrols");
    j.open('[');
    for (const auto& route : ms.patrols) {
        j.open('[');
        for (const Vec3& v : route)
            j.vec(v);
        j.close(']');
    }
    j.close(']');
    j.key("patrol_vehicles");
    j.open('[');
    for (int v : ms.patrolVehicles)
        j.num(v);
    j.close(']');
    j.key("raid");
    j.open('{');
    j.kv("power_target", ms.raid.powerTarget);
    j.kv("lookout", ms.raid.lookout);
    j.kvs("cargo_doors", ms.raid.cargoDoors);
    j.kv("engine_target", ms.raid.engineTarget);
    j.kv("shelter", ms.raid.shelter);
    posts(j, "posts", ms.raid.posts);
    posts(j, "reserve", ms.raid.reserve);
    j.key("rounds");
    j.open('[');
    for (const auto& route : ms.raid.rounds) {
        j.open('[');
        for (const Vec3& v : route)
            j.vec(v);
        j.close(']');
    }
    j.close(']');
    j.close('}');
    j.close('}');

    // Relief et revetement : une grille qui couvre la carte (maille du relief d'origine, 2 m sur une carte
    // plate), puis une grille plus large et plus lache pour les abords (rendu seulement).
    const float cell = m.terrain.flat() ? 2.0f : m.terrain.cell;
    const int nx = static_cast<int>(std::lround((m.bounds.max.x - m.bounds.min.x) / cell)) + 1;
    const int nz = static_cast<int>(std::lround((m.bounds.max.z - m.bounds.min.z) / cell)) + 1;
    const float gcell = (m.bounds.max.x - m.bounds.min.x) > 1000.0f ? 2.0f : 1.0f; // revetement
    const int gx = static_cast<int>(std::lround((m.bounds.max.x - m.bounds.min.x) / gcell)) + 1;
    const int gz = static_cast<int>(std::lround((m.bounds.max.z - m.bounds.min.z) / gcell)) + 1;
    const float ocell = 8.0f;
    const float margin = m.outskirtsWidth;
    const int ox = static_cast<int>(std::lround((m.bounds.max.x - m.bounds.min.x + 2 * margin) / ocell)) + 1;
    const int oz = static_cast<int>(std::lround((m.bounds.max.z - m.bounds.min.z + 2 * margin) / ocell)) + 1;
    j.key("terrain");
    j.open('{');
    j.kn("flat", m.terrain.flat() ? 1 : 0);
    j.kn("cell", cell);
    j.kn("nx", nx);
    j.kn("nz", nz);
    j.kn("ground_cell", gcell);
    j.kn("gx", gx);
    j.kn("gz", gz);
    j.kn("outer_cell", ocell);
    j.kn("ox", ox);
    j.kn("oz", oz);
    j.kn("outer_margin", margin);
    j.kn("min", m.terrain.minHeight);
    j.kn("max", m.terrain.maxHeight);
    j.close('}');
    j.close('}');

    FILE* f = std::fopen((dir + "/" + file + ".json").c_str(), "wb");
    std::fwrite(j.s.data(), 1, j.s.size(), f);
    std::fclose(f);

    f = std::fopen((dir + "/" + file + ".bin").c_str(), "wb");
    std::vector<float> h(static_cast<size_t>(nx) * nz);
    for (int iz = 0; iz < nz; ++iz)
        for (int ix = 0; ix < nx; ++ix)
            h[static_cast<size_t>(iz) * nx + ix] = m.groundHeight(m.bounds.min.x + ix * cell, m.bounds.min.z + iz * cell);
    std::fwrite(h.data(), sizeof(float), h.size(), f);
    std::vector<uint8_t> g(static_cast<size_t>(gx) * gz);
    for (int iz = 0; iz < gz; ++iz)
        for (int ix = 0; ix < gx; ++ix)
            g[static_cast<size_t>(iz) * gx + ix] =
                static_cast<uint8_t>(m.groundAt(m.bounds.min.x + ix * gcell, m.bounds.min.z + iz * gcell));
    std::fwrite(g.data(), 1, g.size(), f);
    std::vector<float> o(static_cast<size_t>(ox) * oz);
    for (int iz = 0; iz < oz; ++iz)
        for (int ix = 0; ix < ox; ++ix)
            o[static_cast<size_t>(iz) * ox + ix] =
                m.outskirtsHeight(m.bounds.min.x - margin + ix * ocell, m.bounds.min.z - margin + iz * ocell);
    std::fwrite(o.data(), sizeof(float), o.size(), f);
    std::fclose(f);

    std::printf("%-20s %6zu blocs %5zu pans %4zu echelles %4zu batiments, relief %d x %d (%g m), %zu lumieres, %zu noeuds de route\n",
                file, m.solids.size(), m.slopes.size(), m.ladders.size(), m.buildings.size(), nx, nz, cell, m.lights.size(),
                m.roads.nodes.size());
}

} // namespace

int main(int argc, char** argv)
{
    const std::string dir = argc > 1 ? argv[1] : ".";
    dump(0, "proving", dir);
    dump(1, "village", dir);
    dump(2, "airport", dir);
    dump(kHarborMapId, "harbor", dir);
    dump(kSummitMapId, "summit", dir);
    dump(kValleyMapId, "valley", dir);
    return 0;
}
