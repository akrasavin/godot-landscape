#pragma once
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>

#include <vector>

namespace godot {

class LandscapeBrush : public RefCounted {
	GDCLASS(LandscapeBrush, RefCounted)

public:
	enum Falloff { FALLOFF_SMOOTH, FALLOFF_LINEAR, FALLOFF_SPHERICAL, FALLOFF_TIP };

private:
	float radius = 8.0f;
	float strength = 0.3f;
	float falloff = 0.5f;
	int falloff_shape = FALLOFF_SMOOTH;
	Ref<Image> alpha;
	std::vector<float> alpha_values;
	Vector2i alpha_size;
	float alpha_rotation = 0.0f;
	bool alpha_tiled = false;
	float alpha_tile_size = 32.0f;
	bool invert = false;

	float sample_alpha(Vector2 p_uv, bool p_repeat) const;

protected:
	static void _bind_methods();

public:
	void set_radius(float p_value) { radius = MAX(p_value, 0.01f); }
	float get_radius() const { return radius; }
	void set_strength(float p_value) { strength = CLAMP(p_value, 0.0f, 1.0f); }
	float get_strength() const { return strength; }
	void set_falloff(float p_value) { falloff = CLAMP(p_value, 0.0f, 1.0f); }
	float get_falloff() const { return falloff; }
	void set_falloff_shape(int p_value) { falloff_shape = CLAMP(p_value, 0, int(FALLOFF_TIP)); }
	int get_falloff_shape() const { return falloff_shape; }
	void set_alpha(const Ref<Image> &p_image);
	Ref<Image> get_alpha() const { return alpha; }
	void set_alpha_rotation(float p_value) { alpha_rotation = p_value; }
	float get_alpha_rotation() const { return alpha_rotation; }
	void set_alpha_tiled(bool p_value) { alpha_tiled = p_value; }
	bool is_alpha_tiled() const { return alpha_tiled; }
	void set_alpha_tile_size(float p_value) { alpha_tile_size = MAX(p_value, 0.01f); }
	float get_alpha_tile_size() const { return alpha_tile_size; }
	void set_invert(bool p_value) { invert = p_value; }
	bool is_inverted() const { return invert; }

	// Brush effect 0..1 at an offset from its centre in metres. The ground position
	// only matters for a tiled alpha, which stays put while the brush moves.
	float weight_at(const Vector2 &p_offset, const Vector2 &p_ground = Vector2()) const;
};

} // namespace godot

VARIANT_ENUM_CAST(godot::LandscapeBrush::Falloff);
