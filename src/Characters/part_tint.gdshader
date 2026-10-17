shader_type canvas_item;

// 部件调色板染色（配合 SkeletonCharacter 图集部件渲染）
// 原理：把图集像素灰度化（保留阴影/高光明度层次），再乘以 tint 作为固有色。
// 好处：图集自带底色不再污染最终颜色（对比 modulate 乘法混色的脏色问题），
// 发色/肤色/衣色与选择器所见即所得，一套灰阶图集即可支撑任意配色。

// 染色目标色（固有色）
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// 对比度增益：把灰阶范围拉开，避免乘色后整体发灰
uniform float contrast : hint_range(0.5, 2.0) = 1.2;

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	float lum = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
	lum = clamp((lum - 0.5) * contrast + 0.5, 0.0, 1.0);
	COLOR = vec4(vec3(lum) * tint.rgb, tex.a * tint.a);
}
