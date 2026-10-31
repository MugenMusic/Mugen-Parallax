// =============================================================================
//  Mugen Visualizer — "looks": memórias e presets
//
//  Um look é a fotografia de todos os controlos visuais (ver paramInLook) mais
//  as 4 cores da paleta Personalizada. É usado em dois sítios:
//    * Memórias A–H: guardadas DENTRO do projeto da DAW
//    * Presets: ficheiros .mvpreset na biblioteca do utilizador (partilhados
//      por todos os projetos) + presets de fábrica "Mugen" embutidos
//
//  Formato de texto simples (um valor por linha), por exemplo:
//      MugenVisualizer-Preset 1
//      name=Túnel Âmbar
//      scene=0
//      feedback=0.820000
//      color1=#2B0B5E
//  Listas guardam o NÚMERO da opção (não muda quando se juntam opções novas).
//  Linhas desconhecidas são ignoradas, por isso versões futuras continuam a
//  ler ficheiros antigos e vice-versa.
//  Código portável (sem macOS): servirá também à versão Windows.
// =============================================================================
#pragma once

#include "params.h"

#include <cstdint>
#include <string>

namespace Mugen {

struct Look
{
	std::string name;
	double values[kNumParams] {};   // normalizado 0..1
	bool has[kNumParams] {};        // o ficheiro definia este controlo?
	uint32_t colors[kNumCustomColors] {};
	bool hasColors = false;

	// Controlos que o look não define ficam com o valor por defeito
	double valueOrDefault (ParamId id) const;
};

// Texto ⇄ look
std::string serializeLook (const Look& look);
bool parseLook (const std::string& text, Look& out);

// Presets de fábrica "Mugen"
int numFactoryLooks ();
const char* factoryLookName (int index);
bool factoryLook (int index, Look& out);

// Nome de ficheiro seguro a partir do nome escrito pelo utilizador
std::string sanitizePresetName (const std::string& name);

} // namespace Mugen
