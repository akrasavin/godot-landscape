#pragma once
#include "landscape_layer.h"

#include <godot_cpp/classes/shader.hpp>
#include <godot_cpp/classes/texture2d_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include <vector>

namespace godot {

// Look of a landscape: up to eight layers. Each Landscape node copies it into its
// own material, so one LandscapeMaterial can be shared by several landscapes.
class LandscapeMaterial : public Resource {
	GDCLASS(LandscapeMaterial, Resource)

public:
	// Same order as PSProcessPreset.Lighting.
	enum Lighting { LIGHTING_PIXEL, LIGHTING_STEPPED, LIGHTING_VERTEX };

private:
	// The textures of one slot, packed; rebuilt only when a texture changes.
	struct Pack {
		std::vector<int64_t> key;
		std::vector<int> slices; // Per layer; -1 without a texture.
		Ref<Texture2DArray> array;
	};

	TypedArray<LandscapeLayer> layers;
	Color base_color = Color(0.36, 0.38, 0.32);
	float height_blend = 0.5f;
	mutable Pack albedo;
	mutable Pack normal;

	void on_layer_changed();
	void update_pack(Pack &r_pack, bool p_normal) const;
	static Ref<Shader> get_retro_shader(int p_lighting, bool p_mesh_piece);

protected:
	static void _bind_methods();

public:
	void set_layers(const TypedArray<LandscapeLayer> &p_layers);
	TypedArray<LandscapeLayer> get_layers() const { return layers; }
	void set_base_color(const Color &p_color);
	Color get_base_color() const { return base_color; }
	void set_height_blend(float p_value);
	float get_height_blend() const { return height_blend; }
	Ref<Texture2DArray> get_albedo_array() const;
	Ref<Texture2DArray> get_normal_array() const;

	Ref<Shader> get_shader(int p_lighting = LIGHTING_PIXEL, bool p_mesh_piece = false) const;
	static void clear_retro_shaders();
	void apply_to(const RID &p_material) const;
	// Gives the automatic layers their share of the base layer's weight.
	void add_auto_weights(PackedFloat32Array &r_weights, float p_height, float p_normal_y) const;
};

} // namespace godot

VARIANT_ENUM_CAST(godot::LandscapeMaterial::Lighting);
