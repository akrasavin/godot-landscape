#include "landscape_layer.h"

#include <godot_cpp/variant/callable_method_pointer.hpp>

#include <cmath>

using namespace godot;

namespace {
// 1 inside the range, fading out over p_blend on both sides of it.
float in_range(float p_value, const Vector2 &p_range, float p_blend) {
	const float blend = MAX(p_blend, 0.001f);
	const auto fade = [](float t) {
		t = CLAMP(t, 0.0f, 1.0f);
		return t * t * (3.0f - 2.0f * t);
	};
	return fade((p_value - float(p_range.x) + blend) / blend) * fade((float(p_range.y) + blend - p_value) / blend);
}
} // namespace

float LandscapeLayer::get_auto_share(float p_height, float p_normal_y) const {
	if (auto_slope == Vector2() && auto_height == Vector2()) {
		return 0.0f;
	}
	float share = 1.0f;
	if (auto_slope != Vector2()) {
		share *= in_range(Math::rad_to_deg(std::acos(CLAMP(p_normal_y, 0.0f, 1.0f))), auto_slope, auto_blend);
	}
	if (auto_height != Vector2()) {
		share *= in_range(p_height, auto_height, auto_blend);
	}
	return share;
}

void LandscapeLayer::replace_texture(Ref<Texture2D> &r_slot, const Ref<Texture2D> &p_texture) {
	if (r_slot == p_texture) {
		return;
	}
	const Callable changed = callable_mp(this, &LandscapeLayer::on_texture_changed);
	if (r_slot.is_valid() && r_slot->is_connected("changed", changed)) {
		r_slot->disconnect("changed", changed);
	}
	r_slot = p_texture;
	// The same texture may sit in both slots; one connection is enough.
	for (const Ref<Texture2D> &texture : { albedo_height, normal_roughness }) {
		if (texture.is_valid() && !texture->is_connected("changed", changed)) {
			texture->connect("changed", changed);
		}
	}
	on_texture_changed();
}

void LandscapeLayer::on_texture_changed() {
	texture_version++;
	emit_changed();
}

void LandscapeLayer::set_layer_name(const String &p_value) {
	layer_name = p_value;
	emit_changed();
}

void LandscapeLayer::set_normal_is_standard(bool p_value) {
	normal_is_standard = p_value;
	emit_changed();
}

void LandscapeLayer::set_roughness(float p_value) {
	roughness = CLAMP(p_value, 0.0f, 1.0f);
	emit_changed();
}

void LandscapeLayer::set_tint(const Color &p_value) {
	tint = p_value;
	emit_changed();
}

void LandscapeLayer::set_tile_size(float p_value) {
	tile_size = MAX(p_value, 0.01f);
	emit_changed();
}

void LandscapeLayer::set_triplanar(bool p_value) {
	triplanar = p_value;
	emit_changed();
}

void LandscapeLayer::set_auto_slope(const Vector2 &p_value) {
	auto_slope = p_value;
	emit_changed();
}

void LandscapeLayer::set_auto_height(const Vector2 &p_value) {
	auto_height = p_value;
	emit_changed();
}

void LandscapeLayer::set_auto_blend(float p_value) {
	auto_blend = MAX(p_value, 0.0f);
	emit_changed();
}

void LandscapeLayer::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_layer_name", "value"), &LandscapeLayer::set_layer_name);
	ClassDB::bind_method(D_METHOD("get_layer_name"), &LandscapeLayer::get_layer_name);
	ClassDB::bind_method(D_METHOD("set_albedo_height", "value"), &LandscapeLayer::set_albedo_height);
	ClassDB::bind_method(D_METHOD("get_albedo_height"), &LandscapeLayer::get_albedo_height);
	ClassDB::bind_method(D_METHOD("set_normal_roughness", "value"), &LandscapeLayer::set_normal_roughness);
	ClassDB::bind_method(D_METHOD("get_normal_roughness"), &LandscapeLayer::get_normal_roughness);
	ClassDB::bind_method(D_METHOD("set_normal_is_standard", "value"), &LandscapeLayer::set_normal_is_standard);
	ClassDB::bind_method(D_METHOD("is_normal_standard"), &LandscapeLayer::is_normal_standard);
	ClassDB::bind_method(D_METHOD("set_roughness", "value"), &LandscapeLayer::set_roughness);
	ClassDB::bind_method(D_METHOD("get_roughness"), &LandscapeLayer::get_roughness);
	ClassDB::bind_method(D_METHOD("set_tint", "value"), &LandscapeLayer::set_tint);
	ClassDB::bind_method(D_METHOD("get_tint"), &LandscapeLayer::get_tint);
	ClassDB::bind_method(D_METHOD("set_tile_size", "value"), &LandscapeLayer::set_tile_size);
	ClassDB::bind_method(D_METHOD("get_tile_size"), &LandscapeLayer::get_tile_size);
	ClassDB::bind_method(D_METHOD("set_triplanar", "value"), &LandscapeLayer::set_triplanar);
	ClassDB::bind_method(D_METHOD("is_triplanar"), &LandscapeLayer::is_triplanar);
	ClassDB::bind_method(D_METHOD("set_auto_slope", "value"), &LandscapeLayer::set_auto_slope);
	ClassDB::bind_method(D_METHOD("get_auto_slope"), &LandscapeLayer::get_auto_slope);
	ClassDB::bind_method(D_METHOD("set_auto_height", "value"), &LandscapeLayer::set_auto_height);
	ClassDB::bind_method(D_METHOD("get_auto_height"), &LandscapeLayer::get_auto_height);
	ClassDB::bind_method(D_METHOD("set_auto_blend", "value"), &LandscapeLayer::set_auto_blend);
	ClassDB::bind_method(D_METHOD("get_auto_blend"), &LandscapeLayer::get_auto_blend);
	ClassDB::bind_method(D_METHOD("get_auto_share", "height", "normal_y"), &LandscapeLayer::get_auto_share);

	ADD_PROPERTY(PropertyInfo(Variant::STRING, "layer_name"), "set_layer_name", "get_layer_name");
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "albedo_height", PROPERTY_HINT_RESOURCE_TYPE, "Texture2D"), "set_albedo_height", "get_albedo_height");
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "normal_roughness", PROPERTY_HINT_RESOURCE_TYPE, "Texture2D"), "set_normal_roughness", "get_normal_roughness");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "normal_is_standard"), "set_normal_is_standard", "is_normal_standard");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "roughness", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_roughness", "get_roughness");
	ADD_PROPERTY(PropertyInfo(Variant::COLOR, "tint", PROPERTY_HINT_COLOR_NO_ALPHA), "set_tint", "get_tint");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "tile_size", PROPERTY_HINT_RANGE, "0.1,64,0.1,or_greater,suffix:m"), "set_tile_size", "get_tile_size");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "triplanar"), "set_triplanar", "is_triplanar");
	ADD_GROUP("Automatic", "auto_");
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2, "auto_slope", PROPERTY_HINT_RANGE, "0,90,0.5,suffix:°"), "set_auto_slope", "get_auto_slope");
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2, "auto_height", PROPERTY_HINT_NONE, "suffix:m"), "set_auto_height", "get_auto_height");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "auto_blend", PROPERTY_HINT_RANGE, "0,45,0.1,or_greater"), "set_auto_blend", "get_auto_blend");
}
