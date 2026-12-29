#version 450
layout(location = 0) out vec4 colour;
uint mix32(uint h) { h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; return h ^ (h >> 16); }
void main()     // nothing in a block of this can be made smaller
{
    const uint at = uint(gl_FragCoord.x) + (uint(gl_FragCoord.y) << 12);
    colour = vec4(mix32(at * 4u + 1u), mix32(at * 4u + 2u), mix32(at * 4u + 3u), mix32(at * 4u + 4u)) / 4294967296.0;
}
