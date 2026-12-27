// Copyright 2026 conglinyizhi
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

///|
/// 消息体与签名不符，或数据被截断。
pub(all) suberror DecodeError {
  DecodeError(String)
}

///|
/// 与 `Encoder` 对应的值解码器：按顺序从消息体里读值，自动处理对齐。
///
/// `data` 必须从 8 字节对齐处开始（消息体总是如此）。
pub struct Decoder {
  data : Bytes
  mut pos : Int32
}

///|
pub fn Decoder::new(data : Bytes) -> Decoder {
  { data, pos: 0, }
}

///|
/// 前进 n 字节，返回前进之前的位置。
fn Decoder::advance(self : Decoder, n : Int32) -> Int32 raise DecodeError {
  let start = self.pos
  if n < 0 || n > self.data.length() - start {
    raise DecodeError("truncated at \{start}")
  }
  self.pos = start + n
  start
}

///|
/// 跳过填充，对齐到 n 字节边界（进入 struct 前用 8）。
pub fn Decoder::align(self : Decoder, n : Int32) -> Unit raise DecodeError {
  ignore(self.advance((n - self.pos % n) % n))
}

///|
/// 读单个字节（y）。
pub fn Decoder::byte(self : Decoder) -> Byte raise DecodeError {
  self.data[self.advance(1)]
}

///|
/// 读 uint32（u）。
pub fn Decoder::u32(self : Decoder) -> Int32 raise DecodeError {
  self.align(4)
  read_u32(self.data, self.advance(4))
}

///|
/// 读布尔（b）。
pub fn Decoder::bool(self : Decoder) -> Bool raise DecodeError {
  self.u32() != 0
}

///|
/// 读字符串（s / o）。
pub fn Decoder::string(self : Decoder) -> String raise DecodeError {
  let len = self.u32()
  self.text(len)
}

///|
/// 读签名（g）。读 variant（v）时，先用它读出签名，再读对应类型的值。
pub fn Decoder::signature(self : Decoder) -> String raise DecodeError {
  let len = self.byte().to_int()
  self.text(len)
}

///|
/// 读 len 字节的 UTF-8 文本和结尾的 NUL。
fn Decoder::text(self : Decoder, len : Int32) -> String raise DecodeError {
  let start = self.advance(len)
  ignore(self.advance(1))
  @utf8.decode(self.data[start:start + len]) catch {
    _ => raise DecodeError("invalid UTF-8 at \{start}")
  }
}

///|
/// 跳过 `signature` 描述的所有值。
pub fn Decoder::skip(
  self : Decoder,
  signature : String,
) -> Unit raise DecodeError {
  let sig = signature.to_array()
  let mut i = 0
  while i < sig.length() {
    i = self.skip_one(sig, i)
  }
}

///|
/// 跳过从 sig[i] 开始的一个完整类型的值，返回下一个类型的位置。
fn Decoder::skip_one(
  self : Decoder,
  sig : Array[Char],
  i : Int32,
) -> Int32 raise DecodeError {
  match sig[i] {
    'y' => ignore(self.advance(1))
    'n' | 'q' => {
      self.align(2)
      ignore(self.advance(2))
    }
    'b' | 'i' | 'u' | 'h' => ignore(self.u32())
    'x' | 't' | 'd' => {
      self.align(8)
      ignore(self.advance(8))
    }
    's' | 'o' => ignore(self.string())
    'g' => ignore(self.signature())
    'v' => self.skip(self.signature())
    'a' => {
      let end = type_end(sig, i + 1)
      let len = self.u32()
      self.align(alignment(sig[i + 1]))
      ignore(self.advance(len))
      return end
    }
    '(' | '{' => {
      let end = type_end(sig, i)
      self.align(8)
      let mut j = i + 1
      while j < end - 1 {
        j = self.skip_one(sig, j)
      }
      return end
    }
    c => raise DecodeError("unknown type '\{c}' in signature")
  }
  i + 1
}

///|
/// 从 sig[i] 开始的一个完整类型的结束位置（不含）。
fn type_end(sig : Array[Char], i : Int32) -> Int32 raise DecodeError {
  let mut depth = 0
  for j = i; j < sig.length(); j = j + 1 {
    match sig[j] {
      'a' => continue
      '(' | '{' => depth = depth + 1
      ')' | '}' => depth = depth - 1
      _ => ()
    }
    if depth == 0 {
      return j + 1
    }
  }
  raise DecodeError("incomplete signature")
}

///|
fn alignment(type_code : Char) -> Int32 {
  match type_code {
    'y' | 'g' | 'v' => 1
    'n' | 'q' => 2
    'x' | 't' | 'd' | '(' | '{' => 8
    _ => 4
  }
}
