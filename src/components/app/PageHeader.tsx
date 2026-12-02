import { motion, useReducedMotion } from "framer-motion";
import type { LucideIcon } from "lucide-react";
import type { ReactNode } from "react";
import cogniMark from "@/assets/cogni-mark.png";

interface PageHeaderProps {
  /** small uppercase label above the title */
  eyebrow?: string;
  title: ReactNode;
  /** rendered after the title in the brand colour */
  accent?: string;
  description?: ReactNode;
  icon?: LucideIcon;
  actions?: ReactNode;
  className?: string;
}

/**
 * Shared signed-in page header in the landing page's language:
 * kicker → large display headline that rises in word by word → lede, with the Cogni mark.
 */
export function PageHeader({ eyebrow, title, accent, description, icon: Icon, actions, className = "" }: PageHeaderProps) {
  const reduce = useReducedMotion();
  const words = typeof title === "string" ? title.split(" ") : null;
  return (
    <header className={`workspace workspace-overview ${className}`}>
      <div className="min-w-0 max-w-3xl">
        {eyebrow && (
          <p className="workspace-kicker mb-3 flex items-center gap-2">
            {Icon && <Icon className="h-3.5 w-3.5" aria-hidden />}
            {eyebrow}
          </p>
        )}
        <h1 className="workspace-heading font-display" aria-label={words ? `${title}${accent ? ` ${accent}` : ""}` : undefined}>
          {words
            ? words.map((w, i) => (
                <motion.span
                  key={i}
                  aria-hidden
                  className="inline-block"
                  initial={reduce ? false : { opacity: 0, y: 18, filter: "blur(6px)" }}
                  animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
                  transition={{ duration: 0.6, delay: 0.06 * i, ease: [0.22, 1, 0.36, 1] }}
                >
                  {w}{i < words.length - 1 ? "\u00a0" : ""}
                </motion.span>
              ))
            : title}
          {accent && <span className="text-muted-foreground" aria-hidden={!!words}> {accent}</span>}
        </h1>
        {description && (
          <motion.p
            initial={reduce ? false : { opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ duration: 0.6, delay: 0.25 }}
            className="mt-4 max-w-2xl text-base leading-relaxed text-muted-foreground"
          >
            {description}
          </motion.p>
        )}
      </div>
      <div className="flex flex-wrap items-center gap-3">
        {actions}
        {!actions && (
          <motion.img
            src={cogniMark}
            alt=""
            className="workspace-mark hidden sm:block"
            initial={reduce ? false : { opacity: 0, scale: 0.8 }}
            animate={{ opacity: 1, scale: 1 }}
            transition={{ type: "spring", stiffness: 140, damping: 18, delay: 0.2 }}
          />
        )}
      </div>
    </header>
  );
}
