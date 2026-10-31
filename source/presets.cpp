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
// 1 = até à 0.0.8 (lista antiga de 18 cenas)
// 2 = 0.0.9 (13 cenas) — ficheiros na versão 1 são convertidos ao abrir
constexpr int kFormatVersion = 2;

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
//   scene:    0 Túnel 1 Nébula 2 Órbita 3 Maré 4 Vitral 5 Pólen 6 Sólidos 7 Yantra
//             8 Áurea 9 Imagem 10 Metatron 11 Toro 12 Templo 13 Réptil
//             14 Mercúrio 15 Giroscópio 16 Medusa
//   bloom:    brilho difuso à volta das luzes (0..1)
//   open:     Abertura da cabeça na Réptil (0 fechada · 0.5 com a música · 1 aberta)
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
	  "scene=4\npalette=0\nsymmetry=6\nsmoothing=0.45\nfeedback=0.45\nzoom=0.56\nrotation=0.52\n"
	  "warp=0.15\nglitch=0.00\nbeat=0.60\nhue=0.10\nbrightness=0.62\nlens=4\nlensamount=0.50\ngrain=0.10\n" },
	{ "Maré de Néon",
	  "scene=3\npalette=2\nsymmetry=0\nsmoothing=0.55\nfeedback=0.40\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.10\nglitch=0.05\nbeat=0.75\nhue=0.80\nbrightness=0.65\nlens=3\nlensamount=0.35\ngrain=0.00\n" },
	{ "Órbita Glitch",
	  "scene=2\npalette=2\nsymmetry=3\nsmoothing=0.25\nfeedback=0.65\nzoom=0.66\nrotation=0.62\n"
	  "warp=0.25\nglitch=0.70\nbeat=0.90\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.50\ngrain=0.15\n" },
	{ "Jardim Mugen",
	  "scene=1\npalette=4\nsymmetry=4\nsmoothing=0.60\nfeedback=0.78\nzoom=0.60\nrotation=0.55\n"
	  "warp=0.45\nglitch=0.00\nbeat=0.55\nhue=0.00\nbrightness=0.60\nlens=2\nlensamount=0.40\ngrain=0.20\n"
	  "color1=#1E3B1A\ncolor2=#6FAF3B\ncolor3=#F2C14E\ncolor4=#F7EDD8\n" },
	{ "Pólen Dourado",
	  "scene=5\npalette=3\nsymmetry=0\nsmoothing=0.55\nfeedback=0.86\nzoom=0.54\nrotation=0.52\n"
	  "warp=0.40\nglitch=0.00\nbeat=0.60\nhue=0.05\nbrightness=0.60\nlens=3\nlensamount=0.40\ngrain=0.15\n" },
	{ "Sólidos em Órbita",
	  "scene=6\npalette=2\nsymmetry=0\nsmoothing=0.40\nfeedback=0.72\nzoom=0.55\nrotation=0.50\n"
	  "warp=0.10\nglitch=0.10\nbeat=0.75\nhue=0.55\nbrightness=0.62\nlens=4\nlensamount=0.35\ngrain=0.05\n" },
	{ "Yantra Dourado",
	  "scene=7\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.50\nzoom=0.51\nrotation=0.50\n"
	  "warp=0.05\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.62\nlens=2\nlensamount=0.35\ngrain=0.25\n"
	  "color1=#2B0505\ncolor2=#B3261E\ncolor3=#F2A93B\ncolor4=#FFE9A8\n" },
	{ "Girassol Áureo",
	  "scene=8\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.55\nzoom=0.52\nrotation=0.52\n"
	  "warp=0.10\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=3\nlensamount=0.30\ngrain=0.15\n"
	  "color1=#2E1B05\ncolor2=#7A5A12\ncolor3=#F5C518\ncolor4=#8DBE4A\n" },
	{ "Metatron Vivo",
	  "scene=10\npalette=2\nsymmetry=0\nsmoothing=0.45\nfeedback=0.60\nzoom=0.52\nrotation=0.50\n"
	  "warp=0.05\nglitch=0.05\nbeat=0.70\nhue=0.60\nbrightness=0.62\nlens=1\nlensamount=0.30\ngrain=0.15\n" },
	{ "Toro de Luz",
	  "scene=11\npalette=0\nsymmetry=0\nsmoothing=0.50\nfeedback=0.80\nzoom=0.55\nrotation=0.52\n"
	  "warp=0.15\nglitch=0.00\nbeat=0.70\nhue=0.15\nbrightness=0.60\nlens=3\nlensamount=0.30\ngrain=0.10\n" },
	{ "Templo Infinito",
	  "scene=12\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.45\nzoom=0.55\nrotation=0.52\n"
	  "warp=0.05\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.30\ngrain=0.15\n"
	  "color1=#05060F\ncolor2=#2E3A8C\ncolor3=#E6A23C\ncolor4=#FFF3D9\n" },
	{ "Medalha de Ouro",
	  "scene=10\npalette=4\nsymmetry=0\nsmoothing=0.45\nfeedback=0.55\nzoom=0.52\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.25\ngrain=0.20\n"
	  "linestyle=3\ntilt=0.35\ncolor1=#120A02\ncolor2=#6B4510\ncolor3=#E3B04B\ncolor4=#FFF0C2\n" },
	{ "Quadro de Giz",
	  "scene=8\npalette=1\nsymmetry=0\nsmoothing=0.45\nfeedback=0.70\nzoom=0.51\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.60\nhue=0.55\nbrightness=0.60\nlens=0\nlensamount=0.30\ngrain=0.30\n"
	  "linestyle=2\ntilt=0.0\n" },
	{ "Réptil Ancestral",
	  "scene=13\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.30\nzoom=0.52\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.62\nlens=1\nlensamount=0.25\ngrain=0.12\n"
	  "tilt=0.25\nopen=0.50\ncolor1=#06040E\ncolor2=#4B23A8\ncolor3=#F0B23C\ncolor4=#C8FF7A\n" },
	{ "Xeno Néon",
	  "scene=13\npalette=2\nsymmetry=0\nsmoothing=0.40\nfeedback=0.45\nzoom=0.55\nrotation=0.56\n"
	  "warp=0.10\nglitch=0.10\nbeat=0.80\nhue=0.00\nbrightness=0.62\nlens=3\nlensamount=0.35\ngrain=0.05\n"
	  "tilt=0.32\nopen=0.75\n" },
	{ "Mercúrio Líquido",
	  "scene=14\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.52\nrotation=0.53\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.30\ngrain=0.06\n"
	  "tilt=0.25\nbloom=0.55\ncolor1=#05060A\ncolor2=#2B3550\ncolor3=#C9D3E6\ncolor4=#7FE3FF\n" },
	{ "Giroscópio de Ouro",
	  "scene=15\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.25\nzoom=0.50\nrotation=0.52\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.60\nlens=1\nlensamount=0.25\ngrain=0.10\n"
	  "tilt=0.30\nbloom=0.65\ncolor1=#070503\ncolor2=#3A2410\ncolor3=#E8B04A\ncolor4=#FFD9A0\n" },
	{ "Medusa Abissal",
	  "scene=16\npalette=4\nsymmetry=0\nsmoothing=0.55\nfeedback=0.35\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.75\nhue=0.00\nbrightness=0.62\nlens=3\nlensamount=0.25\ngrain=0.08\n"
	  "tilt=0.25\nbloom=0.70\ncolor1=#020611\ncolor2=#0B2A55\ncolor3=#57E6FF\ncolor4=#FF7AD9\n" },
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
	int formatVersion = 1;

	while (std::getline (in, line))
	{
		line = trim (line);
		if (first)
		{
			first = false;
			if (line.compare (0, std::strlen (kHeader), kHeader) == 0)
			{
				headerOk = true;
				const int v = std::atoi (line.c_str () + std::strlen (kHeader));
				if (v > 0)
					formatVersion = v;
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
			{
				int index = static_cast<int> (std::lround (v));
				// ficheiros da 0.0.8 ou anteriores: número da cena na lista antiga
				if (id == kParamScene && formatVersion < 2)
					index = legacySceneToCurrent (index);
				look.values[i] = indexToNorm (index, spec.numItems);
			}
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
	std::string text = std::string (kHeader) + " " + std::to_string (kFormatVersion) + "\nname=" + kFactory[index].name + "\n" + kFactory[index].text;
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
