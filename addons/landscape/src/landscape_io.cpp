#include "landscape_io.h"

#include <godot_cpp/classes/file_access.hpp>

#include <cmath>
#include <cstdlib>
#include <cstring>

using namespace godot;

namespace {

constexpr uint8_t PNG_SIGNATURE[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };

uint32_t read_be32(const uint8_t *p) {
	return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

void append_be32(PackedByteArray &r_out, uint32_t p_value) {
	for (int shift = 24; shift >= 0; shift -= 8) {
		r_out.push_back(uint8_t(p_value >> shift));
	}
}

uint32_t crc32(const uint8_t *p_data, int64_t p_size) {
	uint32_t crc = 0xFFFFFFFF;
	for (int64_t i = 0; i < p_size; i++) {
		crc ^= p_data[i];
		for (int bit = 0; bit < 8; bit++) {
			crc = crc & 1 ? crc >> 1 ^ 0xEDB88320 : crc >> 1;
		}
	}
	return ~crc;
}

void append_chunk(PackedByteArray &r_out, const char *p_name, const PackedByteArray &p_data) {
	append_be32(r_out, uint32_t(p_data.size()));
	const int64_t start = r_out.size();
	for (int i = 0; i < 4; i++) {
		r_out.push_back(p_name[i]);
	}
	r_out.append_array(p_data);
	append_be32(r_out, crc32(r_out.ptr() + start, r_out.size() - start));
}

bool is_png(const PackedByteArray &p_file) {
	return p_file.size() > 33 && memcmp(p_file.ptr(), PNG_SIGNATURE, 8) == 0 && memcmp(p_file.ptr() + 12, "IHDR", 4) == 0;
}

int paeth(int a, int b, int c) {
	const int pa = std::abs(b - c), pb = std::abs(a - c), pc = std::abs(a + b - 2 * c);
	return pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
}

// Godot reduces 16-bit PNG files to 8 bits, so they are read here. Takes the first
// colour channel, as values from 0 to 1.
String read_png16(const PackedByteArray &p_file, Vector2i &r_size, PackedFloat32Array &r_values) {
	const uint8_t *file = p_file.ptr();
	const uint32_t width = read_be32(file + 16), height = read_be32(file + 20);
	if (width < 1 || height < 1 || uint64_t(width) * height > uint64_t(LandscapeData::MAX_VERTICES)) {
		return "The image is empty or too large.";
	}
	if (file[28] != 0) {
		return "Interlaced 16-bit PNG files are not supported. Save the image without interlacing.";
	}
	int channels = 0;
	switch (file[25]) {
		case 0:
			channels = 1;
			break;
		case 2:
			channels = 3;
			break;
		case 4:
			channels = 2;
			break;
		case 6:
			channels = 4;
			break;
		default:
			return "The PNG file has an unknown colour type.";
	}
	PackedByteArray packed;
	bool complete = false;
	for (int64_t at = 8; at + 12 <= p_file.size() && !complete;) {
		const int64_t length = read_be32(file + at);
		if (at + 12 + length > p_file.size()) {
			break;
		}
		if (memcmp(file + at + 4, "IDAT", 4) == 0) {
			packed.append_array(p_file.slice(at + 8, at + 8 + length));
		}
		complete = memcmp(file + at + 4, "IEND", 4) == 0;
		at += 12 + length;
	}
	if (!complete || packed.is_empty()) {
		return "The PNG file is incomplete.";
	}
	const int64_t bpp = channels * 2;
	const int64_t row_size = width * bpp;
	PackedByteArray raw = packed.decompress((row_size + 1) * height, FileAccess::COMPRESSION_DEFLATE);
	if (raw.size() != (row_size + 1) * height) {
		return "The PNG file is damaged.";
	}
	r_size = Vector2i(width, height);
	r_values.resize(int64_t(width) * height);
	float *out = r_values.ptrw();
	uint8_t *rows = raw.ptrw();
	const uint8_t *up = nullptr;
	for (int64_t y = 0; y < height; y++) {
		const int filter = rows[y * (row_size + 1)];
		uint8_t *row = rows + y * (row_size + 1) + 1;
		if (filter > 4) {
			return "The PNG file is damaged.";
		}
		for (int64_t i = 0; i < row_size && filter != 0; i++) {
			const int a = i >= bpp ? row[i - bpp] : 0;
			const int b = up != nullptr ? up[i] : 0;
			const int c = up != nullptr && i >= bpp ? up[i - bpp] : 0;
			const int guess = filter == 1 ? a : filter == 2 ? b : filter == 3 ? (a + b) / 2 : paeth(a, b, c);
			row[i] = uint8_t(row[i] + guess);
		}
		for (int64_t x = 0; x < width; x++) {
			*out++ = (row[x * bpp] << 8 | row[x * bpp + 1]) / 65535.0f;
		}
		up = row;
	}
	return String();
}

String read_r16(const PackedByteArray &p_file, Vector2i &r_size, PackedFloat32Array &r_values) {
	const int64_t total = p_file.size() / 2;
	const int64_t side = int64_t(std::sqrt(double(total)) + 0.5);
	if (p_file.size() % 2 != 0 || total < 1 || side * side != total) {
		return "RAW heightmaps must be square and hold 16-bit values.";
	}
	if (total > LandscapeData::MAX_VERTICES) {
		return "The heightmap is too large.";
	}
	r_size = Vector2i(side, side);
	r_values.resize(total);
	float *out = r_values.ptrw();
	const uint8_t *in = p_file.ptr();
	for (int64_t i = 0; i < total; i++) {
		out[i] = (in[i * 2] | in[i * 2 + 1] << 8) / 65535.0f;
	}
	return String();
}

String read_image(const Ref<Image> &p_image, Error p_error, Vector2i &r_size, PackedFloat32Array &r_values) {
	if (p_error != OK || p_image->is_empty()) {
		return "The image could not be read.";
	}
	p_image->convert(Image::FORMAT_RF);
	r_size = p_image->get_size();
	const int64_t total = int64_t(r_size.x) * r_size.y;
	if (total > LandscapeData::MAX_VERTICES) {
		return "The image is too large.";
	}
	const PackedByteArray bytes = p_image->get_data();
	r_values.resize(total);
	memcpy(r_values.ptrw(), bytes.ptr(), total * sizeof(float));
	return String();
}

// Reads any supported file. r_bits is 32 when the values are used as they are.
String read_map(const String &p_path, Vector2i &r_size, PackedFloat32Array &r_values, int &r_bits) {
	const String extension = p_path.get_extension().to_lower();
	if (extension != "png" && extension != "exr" && extension != "r16" && extension != "raw") {
		return "Use a PNG, EXR, R16 or RAW file.";
	}
	if (!FileAccess::file_exists(p_path)) {
		return "The file does not exist.";
	}
	const PackedByteArray file = FileAccess::get_file_as_bytes(p_path);
	if (file.is_empty()) {
		return "The file is empty or cannot be opened.";
	}
	r_bits = 16;
	if (extension == "r16" || extension == "raw") {
		return read_r16(file, r_size, r_values);
	}
	Ref<Image> image;
	image.instantiate();
	if (extension == "exr") {
		r_bits = 32;
		return read_image(image, image->load_exr_from_buffer(file), r_size, r_values);
	}
	if (!is_png(file)) {
		return "This is not a PNG file.";
	}
	if (file[24] == 16) {
		return read_png16(file, r_size, r_values);
	}
	r_bits = 8;
	return read_image(image, image->load_png_from_buffer(file), r_size, r_values);
}

String write_file(const String &p_path, const PackedByteArray &p_bytes) {
	const Ref<FileAccess> file = FileAccess::open(p_path, FileAccess::WRITE);
	if (file.is_null()) {
		return "The file could not be written.";
	}
	file->store_buffer(p_bytes);
	const bool ok = file->get_error() == OK;
	file->close();
	return ok ? String() : String("The file could not be written completely.");
}

} // namespace

Dictionary LandscapeIO::import_heights(const String &p_path, float p_low, float p_high) {
	Dictionary out;
	Vector2i size;
	PackedFloat32Array values;
	int bits = 0;
	const String error = read_map(p_path, size, values, bits);
	out["error"] = error;
	out["bits"] = bits;
	out["image"] = Variant();
	if (!error.is_empty()) {
		return out;
	}
	PackedByteArray bytes;
	bytes.resize(values.size() * sizeof(float));
	float *v = values.ptrw();
	for (int64_t i = 0; i < values.size(); i++) {
		v[i] = !std::isfinite(v[i]) ? 0.0f : bits == 32 ? v[i] : float(p_low + (double(p_high) - p_low) * v[i]);
	}
	memcpy(bytes.ptrw(), v, bytes.size());
	out["image"] = Image::create_from_data(size.x, size.y, false, Image::FORMAT_RF, bytes);
	return out;
}

Dictionary LandscapeIO::export_heights(const Ref<LandscapeData> &p_data, const String &p_path) {
	Dictionary out;
	out["error"] = "The landscape has no terrain data.";
	out["range"] = Vector2();
	if (p_data.is_null() || !p_data->is_valid()) {
		return out;
	}
	const Vector2i size = p_data->get_vertex_count();
	const int64_t total = int64_t(size.x) * size.y;
	const float *heights = p_data->heights_ptr();
	float low = heights[0], high = heights[0];
	for (int64_t i = 1; i < total; i++) {
		low = MIN(low, heights[i]);
		high = MAX(high, heights[i]);
	}
	out["range"] = Vector2(low, high);
	const String extension = p_path.get_extension().to_lower();
	if (extension == "exr") {
		PackedByteArray bytes;
		bytes.resize(total * sizeof(float));
		memcpy(bytes.ptrw(), heights, bytes.size());
		const Error error = Image::create_from_data(size.x, size.y, false, Image::FORMAT_RF, bytes)->save_exr(p_path, true);
		out["error"] = error == OK ? String() : String("The file could not be written.");
		return out;
	}
	if (extension != "png" && extension != "r16" && extension != "raw") {
		out["error"] = "Use a PNG, EXR, R16 or RAW file.";
		return out;
	}
	if (extension != "png" && size.x != size.y) {
		// The format has no room for the size, so readers assume a square.
		out["error"] = "RAW heightmaps must be square, and this landscape is not. Use PNG or EXR.";
		return out;
	}
	const double scale = high > low ? 65535.0 / (double(high) - low) : 0.0;
	const bool png = extension == "png";
	PackedByteArray raw;
	raw.resize(total * 2 + (png ? size.y : 0));
	uint8_t *dst = raw.ptrw();
	for (int64_t i = 0; i < total; i++) {
		if (png && i % size.x == 0) {
			*dst++ = 0; // No filter for this row.
		}
		const uint16_t value = uint16_t(CLAMP((heights[i] - double(low)) * scale + 0.5, 0.0, 65535.0));
		*dst++ = png ? value >> 8 : value & 255;
		*dst++ = png ? value & 255 : value >> 8;
	}
	if (!png) {
		out["error"] = write_file(p_path, raw);
		return out;
	}
	PackedByteArray file;
	for (const uint8_t byte : PNG_SIGNATURE) {
		file.push_back(byte);
	}
	PackedByteArray header;
	append_be32(header, size.x);
	append_be32(header, size.y);
	header.push_back(16); // Bits per value.
	header.resize(13);
	header.ptrw()[9] = header.ptrw()[10] = header.ptrw()[11] = header.ptrw()[12] = 0; // Grey, no interlacing.
	append_chunk(file, "IHDR", header);
	append_chunk(file, "IDAT", raw.compress(FileAccess::COMPRESSION_DEFLATE));
	append_chunk(file, "IEND", PackedByteArray());
	out["error"] = write_file(p_path, file);
	return out;
}

String LandscapeIO::import_weights(const Ref<LandscapeData> &p_data, int p_layer, const String &p_path) {
	if (p_data.is_null() || !p_data->is_valid()) {
		return "The landscape has no terrain data.";
	}
	if (p_layer < 0 || p_layer >= p_data->get_layer_count()) {
		return "This layer does not exist.";
	}
	if (p_data->get_layer_count() < 2) {
		return "A landscape with one layer is covered by it everywhere. Add another layer first.";
	}
	if (p_path.get_extension().to_lower() != "png") {
		return "Use a PNG file.";
	}
	Vector2i size;
	PackedFloat32Array values;
	int bits = 0;
	const String error = read_map(p_path, size, values, bits);
	if (!error.is_empty()) {
		return error;
	}
	const Vector2i count = p_data->get_vertex_count();
	PackedFloat32Array fitted;
	fitted.resize(int64_t(count.x) * count.y);
	LandscapeData::stretch(values.ptr(), size, fitted.ptrw(), count);
	uint8_t *w = p_data->weights_ptrw();
	for (int64_t i = 0; i < fitted.size(); i++, w += LandscapeData::MAX_LAYERS) {
		const int value = CLAMP(int(fitted[i] * 255.0f + 0.5f), 0, 255);
		w[p_layer] = value;
		LandscapeData::normalize_weights(w, 255 - value, p_layer);
	}
	p_data->emit_changed_region(Rect2i(Vector2i(), count), LandscapeData::CHANNEL_WEIGHT);
	return String();
}

String LandscapeIO::export_weights(const Ref<LandscapeData> &p_data, int p_layer, const String &p_path) {
	if (p_data.is_null() || !p_data->is_valid()) {
		return "The landscape has no terrain data.";
	}
	if (p_layer < 0 || p_layer >= p_data->get_layer_count()) {
		return "This layer does not exist.";
	}
	if (p_path.get_extension().to_lower() != "png") {
		return "Use a PNG file.";
	}
	const Vector2i size = p_data->get_vertex_count();
	PackedByteArray bytes;
	bytes.resize(int64_t(size.x) * size.y);
	uint8_t *dst = bytes.ptrw();
	for (int64_t i = 0; i < bytes.size(); i++) {
		dst[i] = p_data->weights_ptr()[i * LandscapeData::MAX_LAYERS + p_layer];
	}
	const Error error = Image::create_from_data(size.x, size.y, false, Image::FORMAT_L8, bytes)->save_png(p_path);
	return error == OK ? String() : String("The file could not be written.");
}

void LandscapeIO::_bind_methods() {
	ClassDB::bind_static_method("LandscapeIO", D_METHOD("import_heights", "path", "low", "high"), &LandscapeIO::import_heights);
	ClassDB::bind_static_method("LandscapeIO", D_METHOD("export_heights", "data", "path"), &LandscapeIO::export_heights);
	ClassDB::bind_static_method("LandscapeIO", D_METHOD("import_weights", "data", "layer", "path"), &LandscapeIO::import_weights);
	ClassDB::bind_static_method("LandscapeIO", D_METHOD("export_weights", "data", "layer", "path"), &LandscapeIO::export_weights);
}
