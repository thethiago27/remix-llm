interface BrandMarkProps {
  compact?: boolean
  inverted?: boolean
}

export function BrandMark({ compact = false, inverted = false }: BrandMarkProps) {
  return (
    <span className="inline-flex items-center gap-2.5 select-none">
      <span
        aria-hidden="true"
        className="inline-flex h-9 w-9 shrink-0 items-center justify-center border-[2.5px] border-ink bg-lime"
      >
        <svg viewBox="0 0 32 32" className="h-5 w-5" fill="none">
          <rect x="5" y="14" width="5" height="12" fill="#0B0B0C" />
          <rect x="13.5" y="6" width="5" height="20" fill="#0B0B0C" />
          <rect x="22" y="10" width="5" height="16" fill="#0B0B0C" />
        </svg>
      </span>
      {!compact && (
        <span
          className={`font-display text-2xl font-black uppercase leading-none tracking-[0.01em] ${
            inverted ? 'text-white' : 'text-ink'
          }`}
        >
          Remix Studio
        </span>
      )}
    </span>
  )
}
