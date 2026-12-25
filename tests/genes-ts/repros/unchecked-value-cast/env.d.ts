declare class RichSenderExtern {
  lastCount: number;
  send(msg: string, count?: number): void;
}

declare module "example-external-pkg" {
  export class Widget {
    private readonly _widgetBrand: symbol;
    readonly id: string;
  }
  export class OtherWidget {
    private readonly _otherWidgetBrand: symbol;
    readonly id: string;
  }
  export class Box<T> {
    private readonly _boxBrand: symbol;
    value: T;
  }
  export namespace Ns {
    export class Handle {
      private readonly _handleBrand: symbol;
      readonly tag: string;
    }
  }
}

declare module "other-external-pkg" {
  export class Widget {
    private readonly _otherPkgBrand: symbol;
    readonly id: string;
  }
}
