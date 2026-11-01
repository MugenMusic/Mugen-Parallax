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
// 2 = 0.0.9 a 0.0.11 (13 → 14 → 17 cenas; os números nunca mudaram de sentido)
// 3 = 0.0.12 (15 cenas: saíram Réptil e Medusa)
// 4 = 0.0.13 (4 cenas novas: Nagasaki, Gaia, Draco, Imagem; 6 efeitos de imagem 3D)
// 5 = 0.0.14 (9 efeitos de imagem: 5 líquidos + 4 em 3D)
// Ficheiros antigos são convertidos ao abrir.
constexpr int kFormatVersion = 5;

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
//   scene:     0 Nagasaki 1 Gaia 2 Draco 3 Imagem 4 Astra
//   dracoform: 0 Auto 1 Serpente 2 Espiral 3 Trança 4 Anel
//   astradensity astrachroma astraspeed (0..1)
//   imagemode: 0 Mármore 1 Arrasto 2 Derreter 3 Redemoinho 4 Cromado
//              5 Relevo 3D 6 Janela 7 Túnel 8 Esfera
//   imgspeed imgscale imgdetail imgflow imgcontrast imgmix (0..1) · imgmirror 0..3
//   palette:   0 Espectro 1 Mono 2 Neon 3 Térmico 4 Personalizada
//   symmetry:  0 Off 1 "2" 2 "3" 3 "4" 4 "5" 5 "6" 6 "8" 7 "12"
//   lens:      0 Nenhuma 1 Película 2 Fuga de luz 3 Bokeh 4 Dupla exposição 5 Reflexo
//   bloom:     brilho difuso (0..1)     tilt: ângulo da câmara (0.25 = normal)
// Zoom e Rotação: 0.5 = parado/normal.
//------------------------------------------------------------------------------
struct FactoryEntry
{
	const char* name;
	const char* text;
};

const FactoryEntry kFactory[] = {
	{ "Nagasaki ao Anoitecer",
	  "scene=0\npalette=4\nsymmetry=0\nsmoothing=0.55\nfeedback=0.20\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=1\nlensamount=0.25\ngrain=0.12\n"
	  "tilt=0.25\nbloom=0.60\ncolor1=#0A0812\ncolor2=#3A1B3F\ncolor3=#F2A65A\ncolor4=#FFD08A\n" },
	{ "Nagasaki Néon",
	  "scene=0\npalette=2\nsymmetry=0\nsmoothing=0.45\nfeedback=0.25\nzoom=0.55\nrotation=0.52\n"
	  "warp=0.00\nglitch=0.05\nbeat=0.80\nhue=0.00\nbrightness=0.62\nlens=3\nlensamount=0.25\ngrain=0.05\n"
	  "tilt=0.22\nbloom=0.75\n" },
	{ "Gaia Viva",
	  "scene=1\npalette=4\nsymmetry=0\nsmoothing=0.55\nfeedback=0.20\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.30\ngrain=0.06\n"
	  "tilt=0.25\nbloom=0.55\ncolor1=#02040A\ncolor2=#0D3B66\ncolor3=#4FD1C5\ncolor4=#B8FF6A\n" },
	{ "Gaia Aurora",
	  "scene=1\npalette=2\nsymmetry=0\nsmoothing=0.50\nfeedback=0.25\nzoom=0.62\nrotation=0.55\n"
	  "warp=0.00\nglitch=0.00\nbeat=0.75\nhue=0.30\nbrightness=0.62\nlens=2\nlensamount=0.30\ngrain=0.08\n"
	  "tilt=0.45\nbloom=0.75\n" },
	{ "Draco Síntese",
	  "scene=2\npalette=4\nsymmetry=0\nsmoothing=0.40\nfeedback=0.30\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.08\nbeat=0.80\nhue=0.00\nbrightness=0.62\nlens=0\nlensamount=0.30\ngrain=0.05\n"
	  "tilt=0.25\nbloom=0.70\ncolor1=#020205\ncolor2=#14163A\ncolor3=#00E5FF\ncolor4=#FF2E88\n" },
	{ "Draco Rubro",
	  "scene=2\npalette=3\nsymmetry=0\nsmoothing=0.45\nfeedback=0.30\nzoom=0.58\nrotation=0.56\n"
	  "warp=0.00\nglitch=0.03\nbeat=0.80\nhue=0.00\nbrightness=0.60\nlens=1\nlensamount=0.30\ngrain=0.10\n"
	  "tilt=0.35\nbloom=0.65\n" },
	{ "Draco Espiral",
	  "scene=2\ndracoform=2\npalette=2\nsymmetry=0\nsmoothing=0.45\nfeedback=0.25\nzoom=0.50\nrotation=0.50\n"
	  "warp=0.00\nglitch=0.04\nbeat=0.80\nhue=0.55\nbrightness=0.62\nlens=0\nlensamount=0.30\ngrain=0.05\n"
	  "tilt=0.25\nbloom=0.75\n" },
	{ "Draco Ouroboros",
	  "scene=2\ndracoform=4\npalette=4\nsymmetry=0\nsmoothing=0.45\nfeedback=0.25\nzoom=0.50\nrotation=0.55\n"
	  "warp=0.00\nglitch=0.02\nbeat=0.75\nhue=0.00\nbrightness=0.60\nlens=3\nlensamount=0.20\ngrain=0.06\n"
	  "tilt=0.30\nbloom=0.70\ncolor1=#050208\ncolor2=#2A0F3D\ncolor3=#FFB000\ncolor4=#FFF3D6\n" },
	{ "Astra Hiperespaço",
	  "scene=4\nastradensity=0.60\nastrachroma=0.70\nastraspeed=0.75\npalette=4\nsymmetry=0\nsmoothing=0.45\n"
	  "feedback=0.20\nzoom=0.50\nrotation=0.50\nwarp=0.00\nglitch=0.00\nbeat=0.85\nhue=0.00\nbrightness=0.60\n"
	  "lens=0\nlensamount=0.30\ngrain=0.04\ntilt=0.25\nbloom=0.75\ncolor1=#010208\ncolor2=#1B2A6B\ncolor3=#7FD8FF\ncolor4=#FFFFFF\n" },
	{ "Astra Poeira de Estrelas",
	  "scene=4\nastradensity=0.80\nastrachroma=0.35\nastraspeed=0.30\npalette=4\nsymmetry=0\nsmoothing=0.55\n"
	  "feedback=0.20\nzoom=0.50\nrotation=0.55\nwarp=0.00\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.58\n"
	  "lens=3\nlensamount=0.20\ngrain=0.08\ntilt=0.25\nbloom=0.60\ncolor1=#08030C\ncolor2=#4A1450\ncolor3=#FF7A59\ncolor4=#FFE9C7\n" },
	{ "Mármore Vivo",
	  "scene=3\nimagemode=0\nimagetint=0.0\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.50\n"
	  "rotation=0.50\nwarp=0.30\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.30\n"
	  "grain=0.04\ntilt=0.25\nbloom=0.40\nimgspeed=0.40\nimgscale=0.35\nimgdetail=0.65\nimgflow=0.60\nimgcontrast=0.55\nimgmix=1.0\nimgmirror=0\n" },
	{ "Rorschach",
	  "scene=3\nimagemode=0\nimagetint=0.0\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.50\n"
	  "rotation=0.50\nwarp=0.30\nglitch=0.00\nbeat=0.70\nhue=0.00\nbrightness=0.62\nlens=0\nlensamount=0.30\n"
	  "grain=0.04\ntilt=0.25\nbloom=0.50\nimgspeed=0.35\nimgscale=0.45\nimgdetail=0.70\nimgflow=0.75\nimgcontrast=0.65\nimgmix=1.0\nimgmirror=3\n" },
	{ "Metal Líquido",
	  "scene=3\nimagemode=4\nimagetint=0.0\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.50\n"
	  "rotation=0.50\nwarp=0.30\nglitch=0.00\nbeat=0.65\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.30\n"
	  "grain=0.03\ntilt=0.25\nbloom=0.60\nimgspeed=0.30\nimgscale=0.30\nimgdetail=0.55\nimgflow=0.55\nimgcontrast=0.55\nimgmix=1.0\nimgmirror=1\n" },
	{ "Imagem em Relevo",
	  "scene=3\nimagemode=5\nimagetint=0.0\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.50\n"
	  "rotation=0.50\nwarp=0.35\nglitch=0.00\nbeat=0.60\nhue=0.00\nbrightness=0.60\nlens=0\nlensamount=0.30\n"
	  "grain=0.05\ntilt=0.25\nbloom=0.45\n" },
	{ "Imagem Planeta",
	  "scene=3\nimagemode=8\nimagetint=0.0\npalette=4\nsymmetry=0\nsmoothing=0.50\nfeedback=0.20\nzoom=0.50\n"
	  "rotation=0.52\nwarp=0.30\nglitch=0.00\nbeat=0.60\nhue=0.00\nbrightness=0.60\nlens=3\nlensamount=0.20\n"
	  "grain=0.05\ntilt=0.30\nbloom=0.60\n" },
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
				// ficheiros antigos: número da cena na lista dessa época
				if (id == kParamScene && formatVersion < 4)
					index = convertScene (index, formatVersion < 2 ? SceneList::V008
					                                               : (formatVersion < 3 ? SceneList::V011 : SceneList::V012));
				// efeitos de imagem antigos: 2D (→ Mármore) ou a lista de 6 da 0.0.13
				if (id == kParamImageMode && formatVersion < 4)
					index = 0;
				else if (id == kParamImageMode && formatVersion < 5)
					index = convertImageModeV013 (index);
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
