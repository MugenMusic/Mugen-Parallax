// =============================================================================
//  Mugen Visualizer — "fábrica" do plugin
//  É aqui que o Ableton/Bitwig descobrem o nome, o fabricante e a categoria.
// =============================================================================
#include "plugin.h"
#include "pluginids.h"
#include "version.h"

#include "public.sdk/source/main/pluginfactory.h"

using namespace Steinberg;
using namespace Steinberg::Vst;

BEGIN_FACTORY_DEF (stringCompanyName, stringCompanyWeb, stringCompanyEmail)

	DEF_CLASS2 (INLINE_UID_FROM_FUID (Mugen::kMugenVisualizerUID),
	            PClassInfo::kManyInstances,   // pode haver várias instâncias
	            kVstAudioEffectClass,         // é um efeito de áudio
	            stringPluginName,             // "Mugen Visualizer"
	            0,                            // processador e controlador juntos (single component)
	            MugenVisualizerCategory,      // "Fx|Analyzer"
	            FULL_VERSION_STR,
	            kVstVersionString,
	            Mugen::MugenVisualizer::createInstance)

END_FACTORY
