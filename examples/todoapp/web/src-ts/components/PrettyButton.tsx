import type { JSX } from "react";

export type PrettyButtonVariant = "primary" | "danger";
export type PrettyButtonType = "button" | "submit";

export type PrettyButtonProps = {
  label: string;
  onClick?: (() => void) | null;
  variant?: PrettyButtonVariant | null;
  buttonType?: PrettyButtonType | null;
  disabled?: boolean | null;
};

export default function PrettyButton(props: PrettyButtonProps): JSX.Element {
  const { label, onClick, variant, buttonType, disabled } = props;

  return (
    <button
      type={buttonType ?? "button"}
      className="pretty-btn"
      data-variant={variant ?? "neutral"}
      disabled={disabled ?? false}
      onClick={onClick ?? undefined}
    >
      {label}
    </button>
  );
}
