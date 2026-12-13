import 'package:Q/src/validation/ValidationException.dart';
import 'package:Q/src/validation/Validator.dart';
import 'package:test/test.dart';

void main() {
  group('Validator 基础', () {
    test('无规则时通过', () {
      Validator validator = Validator();
      expect(validator.isValid, isTrue);
      expect(validator.errorsOrNull(), isNull);
      validator.throwIfInvalid();
    });

    test('required 把 null 与空白字符串都算缺失', () {
      Validator validator = Validator();
      validator.check('a', null).required();
      validator.check('b', '   ').required();
      expect(validator.errors.keys.toSet(), {'a', 'b'});
    });

    test('同一字段只保留第一条错误', () {
      Validator validator = Validator();
      validator.check('name', '').required().minLength(3);
      expect(validator.errors['name'].length, 1);
      expect(validator.errors['name'][0], '不能为空');
    });

    test('throwIfInvalid 抛带明细的 ValidationException', () {
      Validator validator = Validator();
      validator.check('name', '').required();
      expect(() => validator.throwIfInvalid(), throwsA(isA<ValidationException>()));
      try {
        validator.throwIfInvalid();
      } catch (e) {
        expect((e as ValidationException).errors['name'][0], '不能为空');
      }
    });

    test('自定义消息生效', () {
      Validator validator = Validator();
      validator.check('name', '').required('名字必须填');
      expect(validator.errors['name'][0], '名字必须填');
    });
  });

  group('类型校验', () {
    test('integer 接受 int 与数字字符串，拒绝小数与非数字', () {
      expect(_valid((v) => v.check('x', 10).integer(), null), isTrue);
      expect(_valid((v) => v.check('x', '10').integer(), null), isTrue);
      expect(_valid((v) => v.check('x', '10.5').integer(), null), isFalse);
      expect(_valid((v) => v.check('x', 'abc').integer(), null), isFalse);
      expect(_valid((v) => v.check('x', true).integer(), null), isFalse);
    });

    test('number 接受 num 与数字字符串', () {
      expect(_valid((v) => v.check('x', 1.5).number(), null), isTrue);
      expect(_valid((v) => v.check('x', '1.5').number(), null), isTrue);
      expect(_valid((v) => v.check('x', 'x1').number(), null), isFalse);
    });

    test('boolean 接受 bool 与常见字符串写法', () {
      expect(_valid((v) => v.check('x', true).boolean(), null), isTrue);
      expect(_valid((v) => v.check('x', 'TRUE').boolean(), null), isTrue);
      expect(_valid((v) => v.check('x', '0').boolean(), null), isTrue);
      expect(_valid((v) => v.check('x', 'yes').boolean(), null), isFalse);
    });

    test('string 拒绝非字符串', () {
      expect(_valid((v) => v.check('x', 1).string(), null), isFalse);
      expect(_valid((v) => v.check('x', 'a').string(), null), isTrue);
    });
  });

  group('长度、区间与格式', () {
    test('minLength/maxLength 对字符串、List、Map 生效', () {
      expect(_valid((v) => v.check('x', 'ab').minLength(3), null), isFalse);
      expect(_valid((v) => v.check('x', [1, 2]).maxLength(1), null), isFalse);
      expect(_valid((v) => v.check('x', {'a': 1}).minLength(1), null), isTrue);
      expect(_valid((v) => v.check('x', 42).minLength(3), null), isTrue);
    });

    test('range 含端点', () {
      expect(_valid((v) => v.check('x', 1).range(1, 5), null), isTrue);
      expect(_valid((v) => v.check('x', 5).range(1, 5), null), isTrue);
      expect(_valid((v) => v.check('x', 6).range(1, 5), null), isFalse);
      expect(_valid((v) => v.check('x', '0').range(1, 5), null), isFalse);
    });

    test('email 与 pattern', () {
      expect(_valid((v) => v.check('x', 'a@b.com').email(), null), isTrue);
      expect(_valid((v) => v.check('x', 'a@b').email(), null), isFalse);
      expect(_valid((v) => v.check('x', 'abc123').pattern(RegExp(r'^\w+$')), null), isTrue);
      expect(_valid((v) => v.check('x', 'a-b').pattern(RegExp(r'^\w+$')), null), isFalse);
    });

    test('oneOf 只接受枚举内取值', () {
      expect(_valid((v) => v.check('x', 'user').oneOf(['admin', 'user']), null), isTrue);
      expect(_valid((v) => v.check('x', 'root').oneOf(['admin', 'user']), null), isFalse);
    });

    test('null 值跳过非 required 规则', () {
      Validator validator = Validator();
      validator.check('x', null).minLength(3).email().range(1, 2);
      expect(validator.isValid, isTrue);
    });
  });
}

bool _valid(Function builder, dynamic ignored) {
  Validator validator = Validator();
  builder(validator);
  return validator.isValid;
}