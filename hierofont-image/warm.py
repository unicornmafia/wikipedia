import sys, types
class Stub(types.ModuleType):
    def __getattr__(self, name):
        if name.startswith('__'):
            raise AttributeError(name)
        return type(name, (), {})
for n in ('tkinter', 'tkinter.ttk', 'tkinter.font', 'tkhtmlview', 'tkinterweb'):
    sys.modules[n] = Stub(n)
from hieropy import UniParser
UniParser().parse(chr(0x13000))
