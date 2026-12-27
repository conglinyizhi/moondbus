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
/// moondbus 协议层单元测试。
///
/// 字节级协议库最容易在「对齐 / 长度 / 往返一致」上出静默 bug——
/// 这些测试专门覆盖纯逻辑，不需要连总线。

// —— Encoder 基本类型 ——

///|
test "encoder writes u32 little-endian" {
  let e = @src.Encoder::new()
  e.u32(0x12345678)
  let b = e.finish()
  assert_eq(b.length(), 4)
  // 小端：78 56 34 12
  assert_eq(b[0].to_int(), 0x78)
  assert_eq(b[1].to_int(), 0x56)
  assert_eq(b[2].to_int(), 0x34)
  assert_eq(b[3].to_int(), 0x12)
}

///|
test "encoder string has length prefix and NUL" {
  let e = @src.Encoder::new()
  e.string("hi")
  let b = e.finish()
  // u32 长度(2) + "hi" + NUL = 4 + 2 + 1 = 7
  assert_eq(b.length(), 7)
  assert_eq(@src.read_le_u32_at(b, 0), 2)
  assert_eq(b[4].to_int(), 'h'.to_int())
  assert_eq(b[5].to_int(), 'i'.to_int())
  assert_eq(b[6].to_int(), 0) // NUL 结尾
}

///|
test "encoder signature uses single-byte length" {
  let e = @src.Encoder::new()
  e.signature("s")
  let b = e.finish()
  // 单字节长度(1) + "s" + NUL = 3
  assert_eq(b.length(), 3)
  assert_eq(b[0].to_int(), 1)
  assert_eq(b[1].to_int(), 's'.to_int())
  assert_eq(b[2].to_int(), 0)
}

///|
test "encoder aligns to boundary" {
  let e = @src.Encoder::new()
  e.byte(b'\x01') // pos = 1
  e.align(8) // 应补到 8
  assert_eq(e.pos(), 8)
  e.u32(1) // pos = 12
  assert_eq(e.pos(), 12)
}

///|
test "encoder new_at respects base offset" {
  // base=4 表示这段内容在整条消息里从偏移 4 开始
  let e = @src.Encoder::new_at(4)
  assert_eq(e.pos(), 4)
  e.byte(b'\x01') // 绝对 pos = 5
  assert_eq(e.pos(), 5)
  e.align(8) // 补到绝对 8
  assert_eq(e.pos(), 8)
}

// —— variant 编码 ——

///|
test "variant_string writes signature then value" {
  let b = @src.build_variant_string("ok")
  // 签名 "s"(3 字节) + 对齐 + 字符串
  assert_true(b.length() > 3)
  assert_eq(b[0].to_int(), 1) // 签名长度 1
  assert_eq(b[1].to_int(), 's'.to_int())
  assert_eq(b[2].to_int(), 0)
}

///|
test "variant_with encodes arbitrary signature" {
  let e = @src.Encoder::new()
  e.variant_with("i", fn(v) { v.i32(42) })
  let b = e.finish()
  assert_eq(b[0].to_int(), 1) // 签名长度
  assert_eq(b[1].to_int(), 'i'.to_int())
  assert_eq(b[2].to_int(), 0)
}

// —— 消息编解码往返 ——

///|
test "method call roundtrip: header fields parse back" {
  let body = @src.build_variant_string("x")
  let msg = @src.build_method_call(
    "com.example.Dest", "/com/example/Path", "com.example.Iface", "Ping", body, "v",
    7,
  )
  let fields = @src.parse_header_fields(msg)
  match fields.path {
    Some(p) => assert_eq(p, "/com/example/Path")
    None => fail("path not parsed")
  }
  match fields.interface {
    Some(i) => assert_eq(i, "com.example.Iface")
    None => fail("interface not parsed")
  }
  match fields.member {
    Some(m) => assert_eq(m, "Ping")
    None => fail("member not parsed")
  }
  match fields.destination {
    Some(d) => assert_eq(d, "com.example.Dest")
    None => fail("destination not parsed")
  }
}

///|
test "@src.parse_message extracts type and serial" {
  let body = @src.build_variant_string("x")
  let msg = @src.build_method_call("d", "/p", "i", "m", body, "v", 99)
  match @src.parse_message(msg) {
    Some(m) => {
      assert_eq(m.msg_type.to_int(), 1) // METHOD_CALL
      assert_eq(m.serial, 99)
    }
    None => fail("@src.parse_message returned None")
  }
}

///|
test "method call with empty interface omits the field" {
  let body = @src.build_variant_string("x")
  let msg = @src.build_method_call("d", "/p", "", "m", body, "v", 1)
  let fields = @src.parse_header_fields(msg)
  // interface 为空时不写该字段
  assert_true(fields.interface is None)
  // 其它字段仍在
  assert_true(fields.member is Some(_))
}

// —— 字符串读取 ——

///|
test "@src.read_dbus_string reads length-prefixed string" {
  let e = @src.Encoder::new()
  e.string("hello")
  let b = e.finish()
  match @src.read_dbus_string(b, 0) {
    Some(s) => assert_eq(s, "hello")
    None => fail("failed to read string")
  }
}

///|
test "@src.read_dbus_string on truncated data returns None or empty" {
  // 长度声明 100 但实际没数据 —— 不应崩
  let e = @src.Encoder::new()
  e.u32(100)
  let b = e.finish()
  let r = @src.read_dbus_string(b, 0)
  assert_true(r is None || r is Some(""))
}

///|
test "@src.read_le_u32_at reads little-endian u32" {
  let e = @src.Encoder::new()
  e.u32(0xABCD)
  let b = e.finish()
  assert_eq(@src.read_le_u32_at(b, 0), 0xABCD)
}

// —— 健壮性：畸形输入不崩 ——

///|
test "@src.parse_message on too-short data returns None" {
  let short : Bytes = Bytes::makei(4, fn(_) { 0 })
  assert_true(@src.parse_message(short) is None)
}

///|
test "@src.parse_header_fields on too-short data returns empty fields" {
  let short : Bytes = Bytes::makei(4, fn(_) { 0 })
  let f = @src.parse_header_fields(short)
  assert_true(f.path is None)
  assert_true(f.member is None)
}

// —— 数组 / 字典编码 ——

///|
test "array_with writes length prefix" {
  let e = @src.Encoder::new()
  e.array_with(1, fn(a) {
    a.byte(b'\x01')
    a.byte(b'\x02')
  })
  let b = e.finish()
  // 前 4 字节是数组内容字节数
  assert_eq(@src.read_le_u32_at(b, 0), 2)
}

///|
test "@src.build_dict_sv encodes entries" {
  let d = @src.build_dict_sv([("Id", "my-app"), ("Title", "My App")])
  assert_true(d.length() > 0)
  // 数组长度前缀存在
  assert_true(@src.read_le_u32_at(d, 0) > 0)
}

///|
test "@src.build_body_uu encodes two u32" {
  let b = @src.build_body_uu(3, 0)
  assert_eq(b.length(), 8)
  assert_eq(@src.read_le_u32_at(b, 0), 3)
  assert_eq(@src.read_le_u32_at(b, 4), 0)
}

// —— Server 分发类型 ——

///|
test "@src.Reply::make carries body and signature" {
  let r = @src.Reply::make(@src.build_variant_string("pong"), "v")
  assert_eq(r.signature, "v")
  assert_true(r.body.length() > 0)
}

///|
/// `Encoder` 写出的嵌套结构，`Decoder` 能跳过不关心的部分并读回其余的值。
test "decoder round-trips nested values" {
  let e = @src.Encoder::new()
  e.variant_with("(sa{sv}sv)", fn(e) {
    e.struct_with(fn(e) {
      e.string("IBusText")
      e.array_with(8, fn(e) {
        e.struct_with(fn(e) {
          e.string("key")
          e.variant_with("(yad)", fn(e) {
            e.struct_with(fn(e) {
              e.byte(1)
              e.array_with(8, fn(_) {  })
            })
          })
        })
      })
      e.string("日本語")
      e.variant_with("aai", fn(e) {
        e.array_with(4, fn(e) { e.array_with(4, fn(e) { e.i32(7) }) })
      })
    })
  })
  e.u32(3)
  e.bool(true)
  let d = @src.Decoder::new(e.finish())
  assert_eq(d.signature(), "(sa{sv}sv)")
  d.align(8)
  assert_eq(d.string(), "IBusText")
  d.skip("a{sv}")
  assert_eq(d.string(), "日本語")
  d.skip("v")
  assert_eq(d.u32(), 3)
  assert_true(d.bool())

  // 整个 variant 一次跳过
  let d = @src.Decoder::new(e.finish())
  d.skip("v")
  assert_eq(d.u32(), 3)
}

///|
test "decoder rejects truncated data and malformed signatures" {
  let e = @src.Encoder::new()
  e.string("hello")
  let truncated = e.finish()[:6].to_owned()
  assert_true(
    (@src.Decoder::new(truncated).string() catch { _ => "error" }) == "error",
  )
  for signature in ["(s", "a", "?"] {
    let rejected = try @src.Decoder::new(truncated).skip(signature) catch {
      _ => true
    } noraise {
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "error reply carries reply serial and message" {
  let raw = @src.build_error(
    ":1.5", 42, "org.freedesktop.DBus.Error.UnknownMethod", "no such method", 7,
  )
  assert_eq(raw[1].to_int(), 3)
  let fields = @src.parse_header_fields(raw)
  assert_eq(fields.reply_serial, Some(42))
  assert_eq(fields.destination, Some(":1.5"))
  let message = @src.parse_message(raw).unwrap()
  assert_eq(@src.Decoder::new(message.body).string(), "no such method")
}
