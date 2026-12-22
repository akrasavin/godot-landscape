#include "landscape_brush.h"

#include <cmath>

using namespace godot;

void LandscapeBrush::set_alpha(const Ref<Image> &p_image) {
	alpha = p_image;
	alpha_values.clear();
	alpha_size = Vector2i();
	if (alpha.is_null() || alpha->is_empty()) {
		return;
	}
	Ref<Image> image = alpha->duplicate();
	if (image->is_compressed() && image->decompress() != OK) {
		ERR_PRINT("This brush image uses a compression that cannot be read.");
		return;
	}
	image->convert(Image::FORMAT_RF);
	alpha_size = image->get_size();
	const PackedByteArray bytes = image->get_data();
	const float *values = reinterpret_cast<const float *>(bytes.ptr());
	alpha_values.assign(values, values + int64_t(alpha_size.x) * alpha_size.y);
}

float LandscapeBrush::sample_alpha(Vector2 p_uv, bool p_repeat) const {
	if (!p_repeat && (p_uv.x < 0.0f || p_uv.y < 0.0f || p_uv.x > 1.0f || p_uv.y > 1.0f)) {
		return 0.0f;
	}
	const auto pixel = [&](int x, int y) {
		if (p_repeat) {
			x = Math::posmod(x, alpha_size.x);
			y = Math::posmod(y, alpha_size.y);
		} else {
			x = CLAMP(x, 0, alpha_size.x - 1);
			y = CLAMP(y, 0, alpha_size.y - 1);
		}
		return alpha_values[size_t(y) * alpha_size.x + x];
	};
	const float x = p_uv.x * alpha_size.x - 0.5f, y = p_uv.y * alpha_size.y - 0.5f;
	const int x0 = int(std::floor(x)), y0 = int(std::floor(y));
	const float fx = x - x0, fy = y - y0;
	return Math::lerp(Math::lerp(pixel(x0, y0), pixel(x0 + 1, y0), fx), Math::lerp(pixel(x0, y0 + 1), pixel(x0 + 1, y0 + 1), fx), fy);
}

float LandscapeBrush::weight_at(const Vector2 &p_offset, const Vector2 &p_ground) const {
	const float distance = p_offset.length();
	if (distance > radius) {
		return 0.0f;
	}
	float weight = 1.0f;
	const float inner = radius * (1.0f - falloff);
	if (distance > inner) {
		const float t = (distance - inner) / (radius - inner);
		switch (falloff_shape) {
			case FALLOFF_LINEAR:
				weight = 1.0f - t;
				break;
			case FALLOFF_SPHERICAL:
				weight = std::sqrt(1.0f - t * t);
				break;
			case FALLOFF_TIP:
				weight = 1.0f - std::sqrt(1.0f - (1.0f - t) * (1.0f - t));
				break;
			default:
				weight = 1.0f - t * t * (3.0f - 2.0f * t);
		}
	}
	if (!alpha_values.empty()) {
		if (alpha_tiled) {
			weight *= sample_alpha(p_ground.rotated(-alpha_rotation) / alpha_tile_size, true);
		} else {
			weight *= sample_alpha(p_offset.rotated(-alpha_rotation) / (radius * 2.0f) + Vector2(0.5f, 0.5f), false);
		}
	}
	return weight;
}

void LandscapeBrush::_bind_methods() {
#define BRUSH_PROPERTY(m_type, m_name, m_get) \
	ClassDB::bind_method(D_METHOD("set_" #m_name, "value"), &LandscapeBrush::set_##m_name); \
	ClassDB::bind_method(D_METHOD(#m_get), &LandscapeBrush::m_get); \
	ADD_PROPERTY(PropertyInfo(m_type, #m_name), "set_" #m_name, #m_get);

	BRUSH_PROPERTY(Variant::FLOAT, radius, get_radius)
	BRUSH_PROPERTY(Variant::FLOAT, strength, get_strength)
	BRUSH_PROPERTY(Variant::FLOAT, falloff, get_falloff)
	BRUSH_PROPERTY(Variant::INT, falloff_shape, get_falloff_shape)
	ClassDB::bind_method(D_METHOD("set_alpha", "image"), &LandscapeBrush::set_alpha);
	ClassDB::bind_method(D_METHOD("get_alpha"), &LandscapeBrush::get_alpha);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "alpha", PROPERTY_HINT_RESOURCE_TYPE, "Image"), "set_alpha", "get_alpha");
	BRUSH_PROPERTY(Variant::FLOAT, alpha_rotation, get_alpha_rotation)
	BRUSH_PROPERTY(Variant::BOOL, alpha_tiled, is_alpha_tiled)
	BRUSH_PROPERTY(Variant::FLOAT, alpha_tile_size, get_alpha_tile_size)
	BRUSH_PROPERTY(Variant::BOOL, invert, is_inverted)
#undef BRUSH_PROPERTY
	ClassDB::bind_method(D_METHOD("weight_at", "offset", "ground"), &LandscapeBrush::weight_at, DEFVAL(Vector2()));
	BIND_ENUM_CONSTANT(FALLOFF_SMOOTH);
	BIND_ENUM_CONSTANT(FALLOFF_LINEAR);
	BIND_ENUM_CONSTANT(FALLOFF_SPHERICAL);
	BIND_ENUM_CONSTANT(FALLOFF_TIP);
}
