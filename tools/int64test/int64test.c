// int64test [SEED]: divides 64-bit numbers with the steps that our shader compiler makes of a division, and compares with this Mac's processor.
// Runs on this Mac, no tablet, no graphics chip: each step of Mesa's code is carried out here, by Mesa's own table of what an operation does. Build and run: run.sh.
// Four operations of MSL and one more (quotient and remainder, signed and not; nir_imod rounds down), single and two at a time. The reciprocal of the chip
// may be off by one step in the last place: each case is done with the exact one and with both neighbours. Says how many steps a division takes, too.
#include "compiler/nir/nir.h"
#include "compiler/nir/nir_builder.h"
#include "compiler/nir/nir_constant_expressions.h"
#include <inttypes.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

uint32_t nir_debug;                             // Mesa's checker asks for it; the library is built without its checks
static nir_const_value *value;                  // by nir_def.index, NIR_MAX_VEC_COMPONENTS each
static uint64_t out[2], in[2][2];
static int nudge;                               // added to the last place of a reciprocal
static uint64_t steps;

static nir_const_value *of(const nir_def *d) { return value + d->index * NIR_MAX_VEC_COMPONENTS; }

static void alu(nir_alu_instr *a)
{
   nir_const_value src[NIR_ALU_MAX_INPUTS][NIR_MAX_VEC_COMPONENTS], *srcs[NIR_ALU_MAX_INPUTS];
   unsigned bits = 0;
   if (nir_alu_type_get_type_size(nir_op_infos[a->op].output_type) == 0) bits = a->def.bit_size;
   for (unsigned i = 0; i < nir_op_infos[a->op].num_inputs; ++i) {
      if (nir_alu_type_get_type_size(nir_op_infos[a->op].input_types[i]) == 0 && !bits) bits = nir_src_bit_size(a->src[i].src);
      for (unsigned c = 0; c < nir_ssa_alu_instr_src_components(a, i); ++c) src[i][c] = of(a->src[i].src.ssa)[a->src[i].swizzle[c]];
      srcs[i] = src[i];
   }
   nir_eval_const_opcode(a->op, of(&a->def), NULL, a->def.num_components, bits ? bits : 32, srcs, 0);
   if (a->op == nir_op_frcp && nudge)
      for (unsigned c = 0; c < a->def.num_components; ++c) if (isfinite(of(&a->def)[c].f32)) of(&a->def)[c].i32 += nudge;
   ++steps;
}

static nir_block *block(nir_block *b, nir_block *from)        // whence it goes on
{
   // all phis read before any is written
   nir_const_value now[16][NIR_MAX_VEC_COMPONENTS]; unsigned n = 0;
   nir_foreach_phi(phi, b) nir_foreach_phi_src(s, phi) if (s->pred == from) { assert(n < 16); memcpy(now[n++], of(s->src.ssa), sizeof now[0]); }
   unsigned k = 0;
   nir_foreach_phi(phi, b) { assert(k < n); memcpy(of(&phi->def), now[k++], sizeof now[0]); }
   nir_foreach_instr(i, b) {
      switch (i->type) {
      case nir_instr_type_phi: break;
      case nir_instr_type_alu: alu(nir_instr_as_alu(i)); break;
      case nir_instr_type_load_const: memcpy(of(&nir_instr_as_load_const(i)->def), nir_instr_as_load_const(i)->value, sizeof(nir_const_value) * nir_instr_as_load_const(i)->def.num_components); break;
      case nir_instr_type_jump: assert(nir_instr_as_jump(i)->type == nir_jump_break); ++steps; return b->successors[0];
      case nir_instr_type_intrinsic: {
         nir_intrinsic_instr *x = nir_instr_as_intrinsic(i);
         if (x->intrinsic == nir_intrinsic_load_uniform)
            for (unsigned c = 0; c < x->def.num_components; ++c) of(&x->def)[c].u64 = in[nir_intrinsic_base(x)][c];
         else if (x->intrinsic == nir_intrinsic_store_output)
            for (unsigned c = 0; c < nir_src_num_components(x->src[0]); ++c) out[c] = of(x->src[0].ssa)[c].u64;
         else abort();
         break;
      }
      default: abort();
      }
   }
   nir_if *f = nir_block_get_following_if(b);
   if (!f) return b->successors[0];
   ++steps;
   return of(f->condition.ssa)[0].b ? nir_if_first_then_block(f) : nir_if_first_else_block(f);
}

static nir_shader *program(nir_op op, unsigned width, const nir_shader_compiler_options *options)
{
   nir_builder b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE, options, "divide");
   nir_def *n = nir_load_uniform(&b, width, 64, nir_imm_int(&b, 0), .base = 0, .range = 1, .dest_type = nir_type_uint64), *d = nir_load_uniform(&b, width, 64, nir_imm_int(&b, 0), .base = 1, .range = 1, .dest_type = nir_type_uint64);
   nir_store_output(&b, nir_build_alu2(&b, op, n, d), nir_imm_int(&b, 0), .base = 0);
   nir_shader *s = b.shader;
   static const nir_lower_idiv_options idiv = {.allow_fp16 = true, .fp32_udiv_correction = true};      // as ir3_nir.c has it
   nir_lower_int64(s);
   nir_lower_idiv(s, &idiv);
   nir_lower_int64(s);
   for (bool more = true; more;) more = nir_opt_copy_prop(s) | nir_opt_algebraic(s) | nir_opt_constant_folding(s) | nir_opt_cse(s) | nir_opt_dce(s) | nir_opt_dead_cf(s);
   nir_validate_shader(s, "divide");
   nir_foreach_function_impl(impl, s) nir_foreach_block(k, impl) nir_foreach_instr(i, k) {
      const nir_def *def = nir_instr_def(i);
      if (i->type == nir_instr_type_alu && def->bit_size == 64 && nir_instr_as_alu(i)->op != nir_op_pack_64_2x32_split && nir_instr_as_alu(i)->op != nir_op_vec2 && nir_instr_as_alu(i)->op != nir_op_mov)
         { printf("FAILED: %s of 64 bits is left\n", nir_op_infos[nir_instr_as_alu(i)->op].name); exit(1); }
   }
   nir_index_ssa_defs(nir_shader_get_entrypoint(s));
   return s;
}

static uint64_t should(nir_op op, uint64_t n, uint64_t d)
{
   const int64_t a = (int64_t)n, c = (int64_t)d;
   const bool over = a == INT64_MIN && c == -1;                // the processor's answer is as good as any: what wraps around
   switch (op) {
   case nir_op_udiv: return n / d;
   case nir_op_umod: return n % d;
   case nir_op_idiv: return over ? n : (uint64_t)(a / c);
   case nir_op_irem: return over ? 0 : (uint64_t)(a % c);
   case nir_op_imod: { if (over) return 0; const int64_t r = a % c; return (uint64_t)(r && (r < 0) != (c < 0) ? r + c : r); }
   default: abort();
   }
}

static uint64_t some(void)                                      // numbers of every length, and next to borders
{
   uint64_t x = (uint64_t)random() << 42 ^ (uint64_t)random() << 21 ^ (uint64_t)random();
   x >>= random() % 64;
   switch (random() % 8) {
   case 0: x = 1ull << random() % 64; break;
   case 1: x = (1ull << random() % 64) - 1; break;
   case 2: x = (1ull << random() % 64) + 1; break;
   case 3: x &= ~0ull << random() % 64; break;
   }
   return random() % 4 ? x : -x;
}

int main(int count, char **word)
{
   srandom(count > 1 ? (unsigned)atoi(word[1]) : 1);
   glsl_type_singleton_init_or_ref();
   static const nir_shader_compiler_options options = {.lower_int64_options = (nir_lower_int64_options)~0, .lower_mul_high = true, .lower_fdiv = true};
   static const nir_op ops[] = {nir_op_udiv, nir_op_umod, nir_op_idiv, nir_op_irem, nir_op_imod};
   static const uint64_t borders[] = {0, 1, 2, 3, 5, 10, 0x7fffffff, 0x80000000, 0xffffffff, 0x100000000, 0x100000001, 0x7fffffffffffffff, 0x8000000000000000, 0x8000000000000001, 0xfffffffffffffffe, ~0ull};
   unsigned bad = 0; uint64_t done = 0;
   for (unsigned o = 0; o < 5; ++o) for (unsigned width = 1; width < 3; ++width) {
      nir_shader *s = program(ops[o], width, &options);
      nir_function_impl *impl = nir_shader_get_entrypoint(s);
      value = calloc(impl->ssa_alloc, NIR_MAX_VEC_COMPONENTS * sizeof *value);
      unsigned size = 0; nir_foreach_block(k, impl) nir_foreach_instr(i, k) size += i->type == nir_instr_type_alu;
      uint64_t spent[2] = {0, 0}, times[2] = {0, 0};
      const unsigned set = ARRAY_SIZE(borders);
      for (unsigned t = 0; t < 60000 + set * set; ++t) {
         for (unsigned c = 0; c < width; ++c) {
            in[0][c] = t < set * set ? borders[(t + c) / set % set] : some();
            in[1][c] = t < set * set ? borders[(t + c) % set] : some();
            if (t % 3 == 0 && t >= set * set) in[0][c] &= 0xffffffff, in[1][c] &= 0xffffffff;
         }
         nudge = (int)(t / (set * set)) % 3 - 1;
         steps = 0;
         for (nir_block *b = nir_start_block(impl), *from = NULL; b != impl->end_block;) { nir_block *next = block(b, from); from = b; b = next; if (steps > 100000) break; }
         const bool small = !((in[0][0] | in[1][0]) >> 32);
         spent[small] += steps; ++times[small];
         if (steps > 100000) { ++bad; printf("FAILED %s never ends for %#" PRIx64 " and %#" PRIx64 "\n", nir_op_infos[ops[o]].name, in[0][0], in[1][0]); continue; }
         for (unsigned c = 0; c < width; ++c) {
            if (!in[1][c]) continue;                            // by zero: any answer, but it has to end
            ++done;
            if (out[c] != should(ops[o], in[0][c], in[1][c]) && ++bad < 20)
               printf("FAILED %s of %#" PRIx64 " and %#" PRIx64 " is %#" PRIx64 ", not %#" PRIx64 " (width %u, rcp %+d)\n", nir_op_infos[ops[o]].name, in[0][c], in[1][c], out[c], should(ops[o], in[0][c], in[1][c]), width, nudge);
         }
      }
      if (width == 1) printf("%s: %u operations in the program", nir_op_infos[ops[o]].name, size);
      if (width == 1 && times[1]) printf("; %" PRIu64 " steps when both fit in 32 bits, %" PRIu64 " else", spent[1] / times[1], spent[0] / times[0]);
      if (width == 1) printf("\n");
      free(value);
      ralloc_free(s);
   }
   printf("== %" PRIu64 " divisions, %u wrong\n", done, bad);
   return bad != 0;
}
