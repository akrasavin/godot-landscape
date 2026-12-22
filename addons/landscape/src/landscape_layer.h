#pragma once
#include <godot_cpp/classes/resource.hpp>
#include <godot_cpp/classes/texture2d.hpp>

namespace godot {

// One paintable ground surface: textures, tiling and optional automatic rules.
class LandscapeLayer : public Resource {
	GDCLASS(LandscapeLayer, Resource)

	String layer_name = "Layer";
	Ref<Texture2D> albedo_height;
	Ref<Texture2D> normal_roughness;
	bool normal_is_standard = false;
	float roughness = 1.0f;
	Color tint = Color(1, 1, 1);
	float tile_size = 4.0f;
	bool triplanar = false;
	Vector2 auto_slope;
	Vector2 auto_height;
	float auto_blend = 5.0f;
	int texture_version = 0;

	void replace_texture(Ref<Texture2D> &r_slot, const Ref<Texture2D> &p_texture);
	void on_texture_changed();

protected:
	static void _bind_methods();

public:
	void set_layer_name(const String &p_value);
	String get_layer_name() const { return layer_name; }
	void set_albedo_height(const Ref<Texture2D> &p_value) { replace_texture(albedo_height, p_value); }
	Ref<Texture2D> get_albedo_height() const { return albedo_height; }
	void set_normal_roughness(const Ref<Texture2D> &p_value) { replace_texture(normal_roughness, p_value); }
	Ref<Texture2D> get_normal_roughness() const { return normal_roughness; }
	void set_normal_is_standard(bool p_value);
	bool is_normal_standard() const { return normal_is_standard; }
	void set_roughness(float p_value);
	float get_roughness() const { return roughness; }
	void set_tint(const Color &p_value);
	Color get_tint() const { return tint; }
	void set_tile_size(float p_value);
	float get_tile_size() const { return tile_size; }
	void set_triplanar(bool p_value);
	bool is_triplanar() const { return triplanar; }
	void set_auto_slope(const Vector2 &p_value);
	Vector2 get_auto_slope() const { return auto_slope; }
	void set_auto_height(const Vector2 &p_value);
	Vector2 get_auto_height() const { return auto_height; }
	void set_auto_blend(float p_value);
	float get_auto_blend() const { return auto_blend; }

	// Changes whenever a texture's content does.
	int get_texture_version() const { return texture_version; }
	// How much of unpainted ground the rules claim; must match auto_share() in the shader.
	float get_auto_share(float p_height, float p_normal_y) const;
};

} // namespace godot
