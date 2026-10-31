// =============================================================================
//  Mugen Visualizer — "looks": memórias e presets (implementação)
// =============================================================================
#include "presets.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>

namespace Mugen {

namespace {

const char* const kHeader = "MugenVisualizer-Preset";
constexpr int kFormatVersion = 1;

std::string trim (const std::string& s)
{
	size_t a = 0;
	size_t b = s.size ();
	while (a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n'))
		++a;
	while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n'))
		--b;
	return s.substr (a, b - a);
}

bool parseHexColor (const std::string& v, uint32_t& out)
{
	std::string h = v;
	if (!h.empty () && h[0] == '#')
		h = h.substr (1);
	if (h.size () != 6)
		return false;
	char* end = nullptr;
	const unsigned long x = std::strtoul (h.c_str (), &end, 16);
	if (!end || *end != '\0')
		return false;
	out = static_cast<uint32_t> (x) & 0xFFFFFFu;
	return true;
}

//------------------------------------------------------------------------------
// Presets de fábrica. Os valores das listas são o número da opção:
//   scene:    0 Túnel 1 Nébula 2 Grelha 3 Órbita 4 Onda 5 Maré 6 Vitral 7 Raiz 8 Pólen 9 Tinta
//             10 Flor da Vida 11 Sólidos 12 Yantra 13 Áurea 14 Imagem 15 Metatron 16 Toro 17 Templo
//   linestyle: 0 Clássico 1 Néon 2 Giz 3 Ouro 4 Tinta     tilt: 0..1 (inclinação 3D)
//   palette:  0 Espectro 1 Mono 2 Neon 3 Térmico 4 Personalizada
//   symmetry: 0 Off 1 "2" 2 "3" 3 "4" 4 "5" 5 "6" 6 "8" 7 "12"
//   lens:     0 Nenhuma 1 Película 2 Fuga de luz 3 Bokeh 4 Dupla exposição 5 Reflexo
// Zoom e Rotação: 0.5 = parado; acima de 0.5 = para dentro / sentido horário.
//------------------------------------------------------------------------------
struct FactoryEntry
{
	const char* name;
	const char* text;
};

const FactoryEntry kFactory[] = {
	{ "Túnel Âmbar",
	  "scene=0\npalette=3\nsymmetry=5\nsmoothing=0.40\nfeedback=0.82\nzoom=0.70\nrotation=0.58\n"
	  "warp=0.20\nglitch=0.10\nbeat=0.65\nhue=0.00\nbrightness=0.58\nlens=1\nlensamount=0.60\ngrain=0.25\n" },
	{ "Nébula Lenta",
	  "scene=1\npalette=1\nsymmetry=0\nsmoothing=0.80\nfeedback=0.90\nzoom=0.55\nrotation=0.53\n"
	  "warp=0.60\nglitch=0.00\nbeat=0.40\nhue=0.62\nbrightness=0.62\nlens=2\nlensamount=0.50\ngrain=0.30\n" },
	{ "Vitral Sagrado",
	  "scene=6\npalette=0\nsymmetry=6\nsmoothing=0.45\nfeedback=0.45\nzoom=0.56\nrotation=0.52\n"
	  "warp=0.15\nglitch=0.00\nbeat=0.60\nhue=0.10\nbrightness=0.62\nlens=4\nlensamount=0.50\ngrain=0.10\n" },
	{ "Maré de Néon",
	  "scene=5\npalette=2\nsymmetry=0\nsmoothing=0.55\nfeedback=0.40\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.10\nglitch=0.05\nbeat=0.75\nhue=0.80\nbrightness=0.65\nlens=3\nlensamount=0.35\ngrain=0.00\n" },
	{ "Órbita Glitch",
	  "scene=3\npalette=2\nsymmetry=3\nsmoothing=0.25\nfeedback=0.65\nzoom=0.66\nrotation=0.62\n"
	  "warp=0.25\nglitch=0.70\nbeat=0.90\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.50\ngrain=0.15\n" },
	{ "Osciloscópio Verde",
	  "scene=4\npalette=1\nsymmetry=0\nsmoothing=0.30\nfeedback=0.85\nzoom=0.60\nrotation=0.50\n"
	  "warp=0.10\nglitch=0.10\nbeat=0.55\nhue=0.33\nbrightness=0.60\nlens=1\nlensamount=0.40\ngrain=0.50\n" },
	{ "Grelha no Lago",
	  "scene=2\npalette=0\nsymmetry=1\nsmoothing=0.45\nfeedback=0.60\nzoom=0.58\nrotation=0.47\n"
	  "warp=0.50\nglitch=0.10\nbeat=0.60\nhue=0.55\nbrightness=0.60\nlens=5\nlensamount=0.60\ngrain=0.05\n" },
	{ "Jardim Mugen",
	  "scene=1\npalette=4\nsymmetry=4\nsmoothing=0.60\nfeedback=0.78\nzoom=0.60\nrotation=0.55\n"
	  "warp=0.45\nglitch=0.00\nbeat=0.55\nhue=0.00\nbrightness=0.60\nlens=2\nlensamount=0.40\ngrain=0.20\n"
	  "color1=#1E3B1A\ncolor2=#6FAF3B\ncolor3=#F2C14E\ncolor4=#F7EDD8\n" },
	{ "Raiz Profunda",
	  "scene=7\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.80\nzoom=0.53\nrotation=0.51\n"
	  "warp=0.25\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.45\ngrain=0.35\n"
	  "color1=#2A1708\ncolor2=#8C4A1E\ncolor3=#D9A441\ncolor4=#B8E07A\n" },
	{ "Pólen Dourado",
	  "scene=8\npalette=3\nsymmetry=0\nsmoothing=0.55\nfeedback=0.86\nzoom=0.54\nrotation=0.52\n"
	  "warp=0.40\nglitch=0.00\nbeat=0.60\nhue=0.05\nbrightness=0.60\nlens=3\nlensamount=0.40\ngrain=0.15\n" },
	{ "Caderno de Tinta",
	  "scene=9\npalette=1\nsymmetry=0\nsmoothing=0.40\nfeedback=0.96\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.20\nglitch=0.00\nbeat=0.65\nhue=0.58\nbrightness=0.62\nlens=1\nlensamount=0.35\ngrain=0.40\n" },
	{ "Flor de Luz",
	  "scene=10\npalette=4\nsymmetry=0\nsmoothing=0.45\nfeedback=0.62\nzoom=0.53\nrotation=0.51\n"
	  "warp=0.05\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.30\ngrain=0.20\n"
	  "color1=#1A1033\ncolor2=#7A4FD8\ncolor3=#F2B544\ncolor4=#FFF4D6\n" },
	{ "Sólidos em Órbita",
	  "scene=11\npalette=2\nsymmetry=0\nsmoothing=0.40\nfeedback=0.72\nzoom=0.55\nrotation=0.50\n"
	  "warp=0.10\nglitch=0.10\nbeat=0.75\nhue=0.55\nbrightness=0.62\nlens=4\nlensamount=0.35\ngrain=0.05\n" },
	{ "Yantra Dourado",
	  "scene=12\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.50\nzoom=0.51\nrotation=0.50\n"
	  "warp=0.05\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.62\nlens=2\nlensamount=0.35\ngrain=0.25\n"
	  "color1=#2B0505\ncolor2=#B3261E\ncolor3=#F2A93B\ncolor4=#FFE9A8\n" },
	{ "Girassol Áureo",
	  "scene=13\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.55\nzoom=0.52\nrotation=0.52\n"
	  "warp=0.10\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=3\nlensamount=0.30\ngrain=0.15\n"
	  "color1=#2E1B05\ncolor2=#7A5A12\ncolor3=#F5C518\ncolor4=#8DBE4A\n" },
	{ "Metatron Vivo",
	  "scene=15\npalette=2\nsymmetry=0\nsmoothing=0.45\nfeedback=0.60\nzoom=0.52\nrotation=0.50\n"
	  "warp=0.05\nglitch=0.05\nbeat=0.70\nhue=0.60\nbrightness=0.62\nlens=1\nlensamount=0.30\ngrain=0.15\n" },
	{ "Toro de Luz",
	  "scene=16\npalette=0\nsymmetry=0\nsmoothing=0.50\nfeedback=0.80\nzoom=0.55\nrotation=0.52\n"
	  "warp=0.15\nglitch=0.00\nbeat=0.70\nhue=0.15\nbrightness=0.60\nlens=3\nlensamount=0.30\ngrain=0.10\n" },
	{ "Templo Infinito",
	  "scene=17\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.45\nzoom=0.55\nrotation=0.52\n"
	  "warp=0.05\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.30\ngrain=0.15\n"
	  "color1=#05060F\ncolor2=#2E3A8C\ncolor3=#E6A23C\ncolor4=#FFF3D9\n" },
	{ "Medalha de Ouro",
	  "scene=15\npalette=4\nsymmetry=0\nsmoothing=0.45\nfeedback=0.55\nzoom=0.52\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.25\ngrain=0.20\n"
	  "linestyle=3\ntilt=0.35\ncolor1=#120A02\ncolor2=#6B4510\ncolor3=#E3B04B\ncolor4=#FFF0C2\n" },
	{ "Quadro de Giz",
	  "scene=10\npalette=1\nsymmetry=0\nsmoothing=0.45\nfeedback=0.70\nzoom=0.51\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.60\nhue=0.55\nbrightness=0.60\nlens=0\nlensamount=0.30\ngrain=0.30\n"
	  "linestyle=2\ntilt=0.0\n" },
	{ "Mandala de Raízes",
	  "scene=7\npalette=0\nsymmetry=6\nsmoothing=0.45\nfeedback=0.70\nzoom=0.58\nrotation=0.54\n"
	  "warp=0.15\nglitch=0.05\nbeat=0.75\nhue=0.30\nbrightness=0.60\nlens=4\nlensamount=0.40\ngrain=0.10\n" },
};

constexpr int kNumFactory = static_cast<int> (sizeof (kFactory) / sizeof (kFactory[0]));

} // namespace

//------------------------------------------------------------------------------
double Look::valueOrDefault (ParamId id) const
{
	if (id >= kNumParams)
		return 0.0;
	return has[id] ? values[id] : paramSpec (id).defaultNorm;
}

//------------------------------------------------------------------------------
std::string serializeLook (const Look& look)
{
	std::ostringstream out;
	out << kHeader << ' ' << kFormatVersion << '\n';
	if (!look.name.empty ())
		out << "name=" << look.name << '\n';

	char buf[64];
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		const ParamId id = static_cast<ParamId> (i);
		if (!paramInLook (id) || !look.has[i])
			continue;
		const ParamSpec& spec = paramSpec (id);
		if (spec.kind == ParamKind::List)
			std::snprintf (buf, sizeof (buf), "%d", normToIndex (look.values[i], spec.numItems));
		else if (spec.kind == ParamKind::Toggle)
			std::snprintf (buf, sizeof (buf), "%d", look.values[i] >= 0.5 ? 1 : 0);
		else
			std::snprintf (buf, sizeof (buf), "%.6f", look.values[i]);
		out << paramKey (id) << '=' << buf << '\n';
	}

	if (look.hasColors)
	{
		for (int k = 0; k < kNumCustomColors; ++k)
		{
			std::snprintf (buf, sizeof (buf), "#%06X", static_cast<unsigned> (look.colors[k] & 0xFFFFFFu));
			out << "color" << (k + 1) << '=' << buf << '\n';
		}
	}
	return out.str ();
}

//------------------------------------------------------------------------------
bool parseLook (const std::string& text, Look& out)
{
	Look look;
	std::istringstream in (text);
	std::string line;
	bool headerOk = false;
	bool first = true;

	while (std::getline (in, line))
	{
		line = trim (line);
		if (first)
		{
			first = false;
			if (line.compare (0, std::strlen (kHeader), kHeader) == 0)
			{
				headerOk = true;
				continue;
			}
		}
		if (line.empty () || line[0] == '#')
			continue;
		const size_t eq = line.find ('=');
		if (eq == std::string::npos)
			continue;
		const std::string key = trim (line.substr (0, eq));
		const std::string val = trim (line.substr (eq + 1));

		if (key == "name")
		{
			look.name = val;
			continue;
		}
		if (key.size () == 6 && key.compare (0, 5, "color") == 0)
		{
			const int k = key[5] - '1';
			uint32_t rgb = 0;
			if (k >= 0 && k < kNumCustomColors && parseHexColor (val, rgb))
			{
				if (!look.hasColors)
				{
					for (int j = 0; j < kNumCustomColors; ++j)
						look.colors[j] = kDefaultCustomColors[j];
					look.hasColors = true;
				}
				look.colors[k] = rgb;
			}
			continue;
		}

		for (int i = 0; i < static_cast<int> (kNumParams); ++i)
		{
			const ParamId id = static_cast<ParamId> (i);
			if (key != paramKey (id) || !paramInLook (id))
				continue;
			const ParamSpec& spec = paramSpec (id);
			char* end = nullptr;
			const double v = std::strtod (val.c_str (), &end);
			if (end == val.c_str () || !std::isfinite (v))
				break;
			if (spec.kind == ParamKind::List)
				look.values[i] = indexToNorm (static_cast<int> (std::lround (v)), spec.numItems);
			else if (spec.kind == ParamKind::Toggle)
				look.values[i] = v >= 0.5 ? 1.0 : 0.0;
			else
				look.values[i] = std::clamp (v, 0.0, 1.0);
			look.has[i] = true;
			break;
		}
	}

	if (!headerOk)
		return false;
	out = look;
	return true;
}

//------------------------------------------------------------------------------
int numFactoryLooks ()
{
	return kNumFactory;
}

const char* factoryLookName (int index)
{
	return (index >= 0 && index < kNumFactory) ? kFactory[index].name : "";
}

bool factoryLook (int index, Look& out)
{
	if (index < 0 || index >= kNumFactory)
		return false;
	std::string text = std::string (kHeader) + " 1\nname=" + kFactory[index].name + "\n" + kFactory[index].text;
	return parseLook (text, out);
}

//------------------------------------------------------------------------------
std::string sanitizePresetName (const std::string& name)
{
	std::string s;
	for (char c : trim (name))
	{
		if (c == '/' || c == ':' || c == '\\' || c == '\n' || c == '\r' || c == '\t')
			c = '-';
		s += c;
	}
	while (!s.empty () && s[0] == '.')
		s.erase (0, 1);
	if (s.size () > 60)
	{
		// cortar sem partir um carácter acentuado (UTF-8) ao meio
		size_t cut = 60;
		while (cut > 0 && (static_cast<unsigned char> (s[cut]) & 0xC0u) == 0x80u)
			--cut;
		s.resize (cut);
	}
	if (s.empty ())
		s = "Preset";
	return s;
}

} // namespace Mugen
