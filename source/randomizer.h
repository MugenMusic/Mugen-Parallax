// =============================================================================
//  Mugen Visualizer — gerador de looks aleatórios (botão 🎲)
//
//  * Nunca repete: guarda os últimos 1024 looks gerados e rejeita candidatos
//    demasiado parecidos com algum deles (ou com o look atual).
//  * Não é "ruído puro": cada controlo tem uma faixa e uma distribuição
//    pensadas para dar resultados bonitos (ex.: glitch quase sempre baixo,
//    às vezes médio, raramente forte; brilho nunca escuro demais).
//  * Paletas Personalizadas harmoniosas (análogas, complementares, tríades…).
//  Código portável (sem macOS).
// =============================================================================
#pragma once

#include "presets.h"

#include <array>
#include <cstdint>
#include <random>
#include <vector>

namespace Mugen {

enum class RandomMode
{
	All,          // tudo
	AllButScene,  // tudo menos a cena
	SceneColors,  // cena, paleta, matiz e cores
	Motion,       // feedback, zoom, rotação, distorção, suavidade, reação ao beat
	Effects,      // glitch, lente, grão, simetria, tratamento da imagem
	Image         // só a imagem importada: tratamento, tingir, zoom, rotação,
	              // distorção, matiz, paleta, lente, grão, glitch, simetria, feedback
};

class Randomizer
{
public:
	Randomizer ();

	// Gera um look novo a partir do atual. 'hasImage' permite escolher a
	// cena Imagem.
	Look next (const Look& current, RandomMode mode, bool hasImage);

	// Quantos looks já gerou (para mostrar "Aleatório #N")
	uint32_t count () const { return generated; }

	// Para testes: semente fixa
	void seed (uint64_t s) { rng.seed (s); }

	// Distância (0..1) entre dois looks, usada para evitar repetições
	static float distance (const Look& a, const Look& b);

private:
	double uni (double a, double b);
	int pick (int n);
	void randomizeParam (Look& out, ParamId id, bool hasImage);
	void randomColors (Look& out);

	std::mt19937_64 rng;
	std::vector<Look> history;
	uint32_t generated = 0;
};

// Que controlos cada modo muda
bool randomModeTouches (RandomMode mode, ParamId id);

} // namespace Mugen
