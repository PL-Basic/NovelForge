import localUnitTest from './LocalUnit.test';
import novelForgeCoreTest from './NovelForgeCore.test';

export default function testsuite() {
  localUnitTest();
  novelForgeCoreTest();
}
